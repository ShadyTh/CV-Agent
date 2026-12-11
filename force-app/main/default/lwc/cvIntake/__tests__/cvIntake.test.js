import { createElement } from "lwc";
import CvIntake from "c/cvIntake";
import startIngestion from "@salesforce/apex/CvIntakeController.startIngestion";
import ingestAttached from "@salesforce/apex/CvIntakeController.ingestAttached";
import getStatuses from "@salesforce/apex/CvIntakeController.getStatuses";
import retry from "@salesforce/apex/CvIntakeController.retry";
import { getNavigateCalledWith, resetNavigation } from "lightning/navigation";

jest.mock(
  "@salesforce/apex/CvIntakeController.startIngestion",
  () => ({ default: jest.fn() }),
  { virtual: true }
);
jest.mock(
  "@salesforce/apex/CvIntakeController.ingestAttached",
  () => ({ default: jest.fn() }),
  { virtual: true }
);
jest.mock(
  "@salesforce/apex/CvIntakeController.getStatuses",
  () => ({ default: jest.fn() }),
  { virtual: true }
);
jest.mock(
  "@salesforce/apex/CvIntakeController.retry",
  () => ({ default: jest.fn() }),
  { virtual: true }
);

const OPENING_ID = "a01000000000001AAA";
const TOAST = "lightning__showtoast";

const row = (overrides) => ({
  candidateId: "a02000000000001AAA",
  name: "Ana Example",
  fileName: "ana.pdf",
  status: "Ready",
  confidence: "High",
  completeness: 90,
  issueCount: 1,
  suspicious: false,
  canRetry: false,
  ...overrides
});

const READY = row({});
const REVIEW = row({
  candidateId: "a02000000000002AAA",
  name: "Ben Example",
  fileName: "ben.pdf",
  status: "Needs Review",
  confidence: "Low",
  suspicious: true,
  message: "Contains text aimed at AI tools."
});
const FAILED = row({
  candidateId: "a02000000000003AAA",
  name: "Cleo Example",
  fileName: "cleo.pdf",
  status: "Failed",
  confidence: null,
  completeness: null,
  issueCount: null,
  canRetry: true,
  message: "The file could not be read."
});
const PROCESSING = row({ status: "Processing", confidence: null });

// Each then() is one microtask hop; ten covers the chained awaits (action, then refresh).
// Not setTimeout: the polling tests use fake timers.
const flushPromises = () =>
  Array.from({ length: 10 }).reduce(
    (chain) => chain.then(() => undefined),
    Promise.resolve()
  );

async function mount() {
  const element = createElement("c-cv-intake", { is: CvIntake });
  element.recordId = OPENING_ID;
  document.body.appendChild(element);
  await flushPromises();
  return element;
}

const $ = (element, selector) => element.shadowRoot.querySelector(selector);
const $$ = (element, selector) => [
  ...element.shadowRoot.querySelectorAll(selector)
];
const status = (element) => $(element, '[role="status"]').textContent.trim();

describe("c-cv-intake", () => {
  afterEach(() => {
    while (document.body.firstChild) {
      document.body.removeChild(document.body.firstChild);
    }
    jest.clearAllMocks();
    jest.useRealTimers();
    resetNavigation();
  });

  it("lists the opening's CVs with status, warnings and a retry only where allowed", async () => {
    getStatuses.mockResolvedValue([READY, REVIEW, FAILED]);

    const element = await mount();

    expect(getStatuses).toHaveBeenCalledWith({ jobOpeningId: OPENING_ID });
    const rows = $$(element, "tbody tr");
    expect(rows).toHaveLength(3);
    expect(rows[0].querySelector("a").getAttribute("href")).toBe(
      `/lightning/r/Candidate__c/${READY.candidateId}/view`
    );
    expect(rows[0].querySelector(".slds-badge").textContent).toBe("Ready");
    expect(rows[0].textContent).toContain("90%");
    expect(rows[1].querySelector("lightning-icon").alternativeText).toBe(
      "Contains text aimed at AI tools"
    );
    expect(rows[2].textContent).toContain("The file could not be read.");
    const retryButtons = $$(element, "tbody lightning-button-icon");
    expect(retryButtons).toHaveLength(1);
    expect(retryButtons[0].alternativeText).toBe("Process Cleo Example again");
    expect(status(element)).toBe("3 CVs, none still processing.");
  });

  it("says when nothing has been uploaded yet", async () => {
    getStatuses.mockResolvedValue([]);

    const element = await mount();

    expect($(element, "table")).toBeNull();
    expect(status(element)).toBe("No CVs uploaded for this opening yet.");
  });

  it("starts ingestion for the uploaded files and reports each file's outcome", async () => {
    getStatuses.mockResolvedValueOnce([]).mockResolvedValue([READY]);
    startIngestion.mockResolvedValue([
      {
        contentDocumentId: "069000000000001AAA",
        fileName: "ana.pdf",
        outcome: "QUEUED",
        message: "Queued for processing."
      },
      {
        contentDocumentId: "069000000000002AAA",
        fileName: "old.doc",
        outcome: "REJECTED_UNSUPPORTED_FORMAT",
        message: "Save it as PDF or DOCX first."
      },
      {
        contentDocumentId: "069000000000003AAA",
        outcome: "SOMETHING_NEW",
        message: "Unexpected."
      }
    ]);
    const element = await mount();

    $(element, "lightning-file-upload").dispatchEvent(
      new CustomEvent("uploadfinished", {
        detail: {
          files: [
            { documentId: "069000000000001AAA" },
            { documentId: "069000000000002AAA" },
            { documentId: "069000000000003AAA" }
          ]
        }
      })
    );
    await flushPromises();

    expect(startIngestion).toHaveBeenCalledWith({
      jobOpeningId: OPENING_ID,
      contentDocumentIds: [
        "069000000000001AAA",
        "069000000000002AAA",
        "069000000000003AAA"
      ]
    });
    const outcomes = $$(element, "li.outcome");
    expect(outcomes.map((li) => li.textContent)).toEqual([
      "ana.pdf: Queued for processing.",
      "old.doc: Save it as PDF or DOCX first.",
      "File: Unexpected."
    ]);
    expect(
      outcomes.map((li) => li.querySelector("lightning-icon").alternativeText)
    ).toEqual(["Queued", "Not accepted", "Failed"]);
    // The results sit inside a live region that was there before they appeared.
    expect(outcomes[0].closest('[aria-live="polite"]')).not.toBeNull();
    expect(getStatuses).toHaveBeenCalledTimes(2);
    expect($$(element, "tbody tr")).toHaveLength(1);
  });

  it("shows the server's message when ingestion is refused", async () => {
    getStatuses.mockResolvedValue([]);
    startIngestion.mockRejectedValue({
      body: { message: "You can only add CVs to an open opening." }
    });
    const element = await mount();

    $(element, "lightning-file-upload").dispatchEvent(
      new CustomEvent("uploadfinished", {
        detail: { files: [{ documentId: "069000000000001AAA" }] }
      })
    );
    await flushPromises();

    expect($(element, '[role="alert"]').textContent.trim()).toBe(
      "You can only add CVs to an open opening."
    );
    expect($(element, "lightning-spinner")).toBeNull();
  });

  it("shows an alert when the statuses cannot be loaded", async () => {
    getStatuses.mockRejectedValue(new Error("Network down"));

    const element = await mount();

    expect($(element, '[role="alert"]').textContent.trim()).toBe(
      "Network down"
    );
  });

  it("tells the user when every attached file already has a candidate", async () => {
    getStatuses.mockResolvedValue([READY]);
    ingestAttached.mockResolvedValue([]);
    const element = await mount();
    const toast = jest.fn();
    element.addEventListener(TOAST, toast);

    $(element, "lightning-button").click();
    await flushPromises();

    expect(ingestAttached).toHaveBeenCalledWith({ jobOpeningId: OPENING_ID });
    expect(toast).toHaveBeenCalledTimes(1);
    expect(toast.mock.calls[0][0].detail.title).toBe("Nothing new");
  });

  it("polls while CVs are processing, backs off, and stops when they are done", async () => {
    jest.useFakeTimers();
    getStatuses
      .mockResolvedValueOnce([PROCESSING])
      .mockResolvedValueOnce([PROCESSING])
      .mockResolvedValue([READY]);

    const element = await mount();
    expect(status(element)).toBe("1 of 1 CV still processing…");
    expect(getStatuses).toHaveBeenCalledTimes(1);

    jest.advanceTimersByTime(3000);
    await flushPromises();
    expect(getStatuses).toHaveBeenCalledTimes(2);

    // The second wait is 1.5 times longer.
    jest.advanceTimersByTime(4499);
    await flushPromises();
    expect(getStatuses).toHaveBeenCalledTimes(2);
    jest.advanceTimersByTime(1);
    await flushPromises();
    expect(getStatuses).toHaveBeenCalledTimes(3);
    expect(status(element)).toBe("1 CV, none still processing.");

    jest.advanceTimersByTime(60000);
    await flushPromises();
    expect(getStatuses).toHaveBeenCalledTimes(3);
  });

  it("stops polling when it leaves the page", async () => {
    jest.useFakeTimers();
    getStatuses.mockResolvedValue([PROCESSING]);
    const element = await mount();

    document.body.removeChild(element);
    jest.advanceTimersByTime(60000);
    await flushPromises();

    expect(getStatuses).toHaveBeenCalledTimes(1);
  });

  it("processes a failed CV again from its row", async () => {
    getStatuses.mockResolvedValue([FAILED]);
    retry.mockResolvedValue();
    const element = await mount();

    $(element, "tbody lightning-button-icon").click();
    await flushPromises();

    expect(retry).toHaveBeenCalledWith({ candidateId: FAILED.candidateId });
    expect(getStatuses).toHaveBeenCalledTimes(2);
  });

  it("reports a refused retry in a toast", async () => {
    getStatuses.mockResolvedValue([FAILED]);
    retry.mockRejectedValue({
      body: { message: "Only the owner can process this CV again." }
    });
    const element = await mount();
    const toast = jest.fn();
    element.addEventListener(TOAST, toast);

    $(element, "tbody lightning-button-icon").click();
    await flushPromises();

    expect(toast.mock.calls[0][0].detail).toMatchObject({
      title: "Could not process again",
      message: "Only the owner can process this CV again.",
      variant: "error"
    });
  });

  it("opens the candidate record through Lightning navigation", async () => {
    getStatuses.mockResolvedValue([READY]);
    const element = await mount();

    $(element, "tbody a").click();

    expect(getNavigateCalledWith().pageReference).toEqual({
      type: "standard__recordPage",
      attributes: {
        recordId: READY.candidateId,
        objectApiName: "Candidate__c",
        actionName: "view"
      }
    });
  });
});
