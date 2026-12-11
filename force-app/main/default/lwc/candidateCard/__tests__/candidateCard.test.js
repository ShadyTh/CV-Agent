import { createElement } from "lwc";
import CandidateCard from "c/candidateCard";
import getCard from "@salesforce/apex/CandidateCardController.getCard";
import retry from "@salesforce/apex/CvIntakeController.retry";
import { getNavigateCalledWith, resetNavigation } from "lightning/navigation";

jest.mock(
  "@salesforce/apex/CandidateCardController.getCard",
  () => ({ default: jest.fn() }),
  { virtual: true }
);
jest.mock(
  "@salesforce/apex/CvIntakeController.retry",
  () => ({ default: jest.fn() }),
  { virtual: true }
);

const CANDIDATE_ID = "a02000000000001AAA";
const TOAST = "lightning__showtoast";

const CARD = {
  person: {
    fullName: {
      value: "Ana Example",
      status: "EXTRACTED",
      ref: 1,
      quote: "Ana Example",
      verified: true
    },
    email: {
      value: "ana(at)example",
      status: "EXTRACTED",
      ref: 2,
      verified: true,
      note: "Does not look like an email address."
    },
    phone: { status: "MISSING" },
    location: {
      value: "Utrecht",
      status: "EXTRACTED",
      ref: 2,
      verified: false
    },
    links: []
  },
  headline: { value: "Developer", status: "EXTRACTED", ref: 2, verified: true },
  experience: [
    {
      title: "Developer",
      company: "Acme",
      startRaw: "2020",
      endRaw: "Present",
      months: 30,
      precision: "YEAR",
      lineStart: 3,
      lineEnd: 3,
      verified: true,
      skills: ["Apex"],
      highlights: []
    }
  ],
  totalExperience: { computedYears: 2.5, status: "EXTRACTED" },
  skills: [
    { name: "Apex", strength: "IN_ROLE", ref: 3, verified: true },
    { name: "Kubernetes", strength: "LISTED_ONLY", verified: false }
  ],
  education: [],
  certifications: [],
  languages: [],
  dataQuality: {
    completenessPct: 78,
    confidence: "Medium",
    verificationRate: 0.9,
    needsReview: true,
    reviewReasons: ["Text was transcribed by AI."],
    issues: [
      { type: "GAP_NOTE", severity: "INFO", message: "Gap of 18 months." },
      {
        type: "UNVERIFIED",
        severity: "WARNING",
        message: "Kubernetes was not found.",
        refs: [7]
      }
    ]
  },
  provenance: { fileName: "ana.pdf", extractionVersion: "v1" }
};

const cardData = (overrides) => ({
  candidateId: CANDIDATE_ID,
  name: "Ana Example",
  status: "Ready",
  fileName: "ana.pdf",
  sourceDocumentId: "069000000000001AAA",
  textSource: "LLM Transcription",
  cardJson: JSON.stringify(CARD),
  cvText: "Ana Example\nDeveloper, Utrecht\nDeveloper at Acme, 2020 - Present",
  canRetry: true,
  ...overrides
});

// Each then() is one microtask hop; ten covers the chained awaits (action, then refresh).
// Not setTimeout: the polling tests use fake timers.
const flushPromises = () =>
  Array.from({ length: 10 }).reduce(
    (chain) => chain.then(() => undefined),
    Promise.resolve()
  );

async function mount() {
  const element = createElement("c-candidate-card", { is: CandidateCard });
  element.recordId = CANDIDATE_ID;
  document.body.appendChild(element);
  await flushPromises();
  return element;
}

const $ = (element, selector) => element.shadowRoot.querySelector(selector);
const $$ = (element, selector) => [
  ...element.shadowRoot.querySelectorAll(selector)
];
const text = (node) => node.textContent.replace(/\s+/g, " ").trim();
const buttonLabelled = (element, label) =>
  $$(element, "lightning-button").find((b) => b.label === label);

describe("c-candidate-card", () => {
  afterEach(() => {
    while (document.body.firstChild) {
      document.body.removeChild(document.body.firstChild);
    }
    jest.clearAllMocks();
    jest.useRealTimers();
    resetNavigation();
  });

  it("shows status, data quality and the profile as labelled values", async () => {
    getCard.mockResolvedValue(cardData());

    const element = await mount();

    expect(getCard).toHaveBeenCalledWith({ candidateId: CANDIDATE_ID });
    const badges = $$(element, ".status-line .slds-badge").map(text);
    expect(badges).toEqual([
      "Ready",
      "Data confidence: Medium",
      "Completeness 78%",
      "Verified evidence 90%"
    ]);
    expect(text($(element, ".status-line"))).toContain(
      "Text transcribed from the PDF by AI"
    );
    expect(text($(element, '[role="note"]'))).toContain(
      "Text was transcribed by AI."
    );

    // Issues: warnings before info.
    expect($$(element, "li.issue").map(text)).toEqual([
      "Unverified: Kubernetes was not found.(line 7)",
      "Gap (never scored): Gap of 18 months."
    ]);

    // Profile is a description list, so each value is read with its label.
    const rows = Object.fromEntries(
      $$(element, "dl .field-row").map((row) => [
        text(row.querySelector("dt")),
        row.querySelector("dd")
      ])
    );
    expect(text(rows.Phone)).toBe("Not stated in the CV");
    expect(text(rows.Location)).toBe("Utrecht, Unverified");
    // Notes are visible text, not a hover-only tooltip.
    expect(text(rows.Email)).toContain("Does not look like an email address.");
    expect(rows.Name.querySelector("lightning-icon").alternativeText).toBe(
      "“Ana Example” (line 1)"
    );

    // An unverified skill says so to screen readers, not only with a strikethrough.
    expect(text($(element, ".skill_unverified"))).toBe(
      "Kubernetes (unverified)"
    );
    expect(text(element.shadowRoot)).toContain(
      "Source: ana.pdf · v1 · extracted"
    );
  });

  it("opens the legend and the CV text as disclosures that report their state", async () => {
    getCard.mockResolvedValue(cardData());
    const element = await mount();
    const legendToggle = $(element, "button.legend-toggle");
    const textToggle = $(element, "button.text-toggle");

    expect(legendToggle.getAttribute("aria-expanded")).toBe("false");
    expect(text(textToggle)).toBe("Show CV text (3 lines)");
    expect($(element, "ol.cv-text")).toBeNull();

    legendToggle.click();
    textToggle.click();
    await flushPromises();

    expect(legendToggle.getAttribute("aria-expanded")).toBe("true");
    expect(text(legendToggle)).toBe("Hide legend");
    const legend = $(element, "dl[id^='legend']");
    expect(legend.querySelectorAll("dt")).toHaveLength(5);
    expect(legendToggle.getAttribute("aria-controls")).toBe(legend.id);

    expect(textToggle.getAttribute("aria-expanded")).toBe("true");
    const cvText = $(element, "ol.cv-text");
    expect(textToggle.getAttribute("aria-controls")).toBe(cvText.id);
    // The scrollable text can be reached with the keyboard, and each line number is read out.
    expect(cvText.getAttribute("tabindex")).toBe("0");
    const lines = [...cvText.querySelectorAll("li")];
    expect(lines).toHaveLength(3);
    expect(text(lines[1])).toBe("Line 2: Developer, Utrecht");
  });

  it("falls back to a message when the card JSON cannot be read", async () => {
    getCard.mockResolvedValue(cardData({ cardJson: '{"not": "a card"}' }));

    const element = await mount();

    expect(text($(element, ".slds-alert_warning"))).toContain(
      "The Candidate Card could not be displayed."
    );
    expect($(element, "section")).toBeNull();
    expect($(element, "button.text-toggle")).not.toBeNull();
  });

  it("shows why processing failed and offers to process the CV again", async () => {
    getCard.mockResolvedValue(
      cardData({
        status: "Failed",
        message: "The file could not be read.",
        cardJson: null,
        cvText: null
      })
    );

    const element = await mount();

    expect(text($(element, ".slds-alert_error"))).toBe(
      "Processing failed: The file could not be read."
    );
    expect(buttonLabelled(element, "Process again")).toBeDefined();
    expect($(element, "button.text-toggle")).toBeNull();
  });

  it("shows an alert when the card cannot be loaded", async () => {
    getCard.mockRejectedValue({ body: { message: "Insufficient access." } });

    const element = await mount();

    expect(text($(element, '[role="alert"]'))).toBe("Insufficient access.");
    expect($(element, "lightning-spinner")).toBeNull();
  });

  it("polls while the CV is being read and announces when the card is ready", async () => {
    jest.useFakeTimers();
    getCard
      .mockResolvedValueOnce(
        cardData({ status: "Processing", cardJson: null, cvText: null })
      )
      .mockResolvedValue(cardData());

    const element = await mount();
    expect(text($(element, ".slds-box[role='status']"))).toContain(
      "The CV is being read."
    );
    expect(buttonLabelled(element, "Process again")).toBeUndefined();

    jest.advanceTimersByTime(3000);
    await flushPromises();

    expect(getCard).toHaveBeenCalledTimes(2);
    expect($(element, ".slds-box[role='status']")).toBeNull();
    expect(text($(element, "p.slds-assistive-text[role='status']"))).toBe(
      "Processing finished: Ready."
    );
    expect($$(element, "section").length).toBeGreaterThan(0);

    jest.advanceTimersByTime(60000);
    await flushPromises();
    expect(getCard).toHaveBeenCalledTimes(2);
  });

  it("opens the original file in the file preview", async () => {
    getCard.mockResolvedValue(cardData());
    const element = await mount();

    buttonLabelled(element, "Open original CV").click();

    expect(getNavigateCalledWith().pageReference).toEqual({
      type: "standard__namedPage",
      attributes: { pageName: "filePreview" },
      state: { selectedRecordId: "069000000000001AAA" }
    });
  });

  it("queues the CV again and reloads the card", async () => {
    getCard.mockResolvedValue(cardData({ status: "Needs Review" }));
    retry.mockResolvedValue();
    const element = await mount();
    const toast = jest.fn();
    element.addEventListener(TOAST, toast);

    buttonLabelled(element, "Process again").click();
    await flushPromises();

    expect(retry).toHaveBeenCalledWith({ candidateId: CANDIDATE_ID });
    expect(toast.mock.calls[0][0].detail.title).toBe("CV queued");
    expect(getCard).toHaveBeenCalledTimes(2);
  });

  it("reports a refused retry in an error toast", async () => {
    getCard.mockResolvedValue(cardData({ status: "Needs Review" }));
    retry.mockRejectedValue({
      body: { message: "Only the owner can process this CV again." }
    });
    const element = await mount();
    const toast = jest.fn();
    element.addEventListener(TOAST, toast);

    buttonLabelled(element, "Process again").click();
    await flushPromises();

    expect(toast.mock.calls[0][0].detail).toMatchObject({
      title: "Could not process again",
      message: "Only the owner can process this CV again.",
      variant: "error"
    });
    expect(buttonLabelled(element, "Process again").disabled).toBe(false);
  });
});
