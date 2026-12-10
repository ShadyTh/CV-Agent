import { LightningElement, api } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import startIngestion from "@salesforce/apex/CvIntakeController.startIngestion";
import ingestAttached from "@salesforce/apex/CvIntakeController.ingestAttached";
import getStatuses from "@salesforce/apex/CvIntakeController.getStatuses";
import retry from "@salesforce/apex/CvIntakeController.retry";

const ACCEPTED_FORMATS = [".pdf", ".docx", ".doc", ".txt"];
const PENDING = new Set(["Queued", "Processing"]);
const FIRST_DELAY_MS = 3000;
const MAX_DELAY_MS = 15000;
const MAX_POLLS = 120;

const STATUS_BADGES = {
  Queued: "slds-badge slds-badge_lightest",
  Processing: "slds-badge slds-badge_lightest",
  Ready: "slds-badge slds-theme_success",
  "Needs Review": "slds-badge slds-theme_warning",
  Failed: "slds-badge slds-theme_error"
};

const OUTCOMES = {
  QUEUED: { icon: "utility:success", variant: "success", label: "Queued" },
  DUPLICATE: { icon: "utility:info", variant: "", label: "Duplicate" },
  REJECTED_UNSUPPORTED_FORMAT: {
    icon: "utility:warning",
    variant: "warning",
    label: "Not accepted"
  },
  REJECTED_TOO_LARGE: {
    icon: "utility:warning",
    variant: "warning",
    label: "Not accepted"
  },
  REJECTED_EMPTY: {
    icon: "utility:warning",
    variant: "warning",
    label: "Not accepted"
  },
  REJECTED_NOT_ATTACHED: {
    icon: "utility:warning",
    variant: "warning",
    label: "Not accepted"
  },
  FAILED: { icon: "utility:error", variant: "error", label: "Failed" }
};

/**
 * CV intake on the Job Opening page: upload CVs, follow their processing, open the resulting candidates.
 */
export default class CvIntake extends NavigationMixin(LightningElement) {
  @api recordId;

  acceptedFormats = ACCEPTED_FORMATS;
  rows = [];
  outcomes = [];
  error;
  busy = false;
  loaded = false;

  pollTimer;
  pollDelay = FIRST_DELAY_MS;
  polls = 0;

  connectedCallback() {
    this.refresh();
  }

  disconnectedCallback() {
    this.stopPolling();
  }

  async handleUploadFinished(event) {
    const ids = event.detail.files.map((file) => file.documentId);
    await this.run(() =>
      startIngestion({ jobOpeningId: this.recordId, contentDocumentIds: ids })
    );
  }

  async handleIngestAttached() {
    await this.run(() => ingestAttached({ jobOpeningId: this.recordId }));
  }

  async run(action) {
    this.busy = true;
    this.error = undefined;
    try {
      const results = await action();
      this.outcomes = results.map((result, i) => {
        const outcome = OUTCOMES[result.outcome] || OUTCOMES.FAILED;
        return {
          key: `${result.contentDocumentId}-${i}`,
          fileName: result.fileName || "File",
          message: result.message,
          ...outcome
        };
      });
      if (results.length === 0) {
        this.dispatchEvent(
          new ShowToastEvent({
            title: "Nothing new",
            message: "Every attached file already has a candidate."
          })
        );
      }
      this.polls = 0;
      this.pollDelay = FIRST_DELAY_MS;
      await this.refresh();
    } catch (e) {
      this.error = messageOf(e);
    } finally {
      this.busy = false;
    }
  }

  async refresh() {
    try {
      const statuses = await getStatuses({ jobOpeningId: this.recordId });
      this.rows = statuses.map((row) => ({
        ...row,
        url: `/lightning/r/Candidate__c/${row.candidateId}/view`,
        badgeClass: STATUS_BADGES[row.status] || "slds-badge",
        pending: PENDING.has(row.status),
        completenessLabel:
          row.completeness === undefined || row.completeness === null
            ? ""
            : `${row.completeness}%`,
        retryLabel: `Process ${row.name} again`
      }));
      if (this.rows.some((row) => row.pending)) {
        this.schedulePoll();
      } else {
        this.stopPolling();
      }
    } catch (e) {
      this.error = messageOf(e);
      this.stopPolling();
    } finally {
      this.loaded = true;
    }
  }

  schedulePoll() {
    this.stopPolling();
    if (this.polls >= MAX_POLLS) {
      return;
    }
    // Polling is the simplest reliable way to follow async jobs from a record page.
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.pollTimer = setTimeout(() => {
      this.polls += 1;
      this.pollDelay = Math.min(Math.round(this.pollDelay * 1.5), MAX_DELAY_MS);
      this.refresh();
    }, this.pollDelay);
  }

  stopPolling() {
    if (this.pollTimer) {
      clearTimeout(this.pollTimer);
      this.pollTimer = undefined;
    }
  }

  async handleRetry(event) {
    const candidateId = event.currentTarget.dataset.id;
    try {
      await retry({ candidateId });
      this.polls = 0;
      this.pollDelay = FIRST_DELAY_MS;
      await this.refresh();
    } catch (e) {
      this.dispatchEvent(
        new ShowToastEvent({
          title: "Could not process again",
          message: messageOf(e),
          variant: "error"
        })
      );
    }
  }

  handleOpen(event) {
    event.preventDefault();
    this[NavigationMixin.Navigate]({
      type: "standard__recordPage",
      attributes: {
        recordId: event.currentTarget.dataset.id,
        objectApiName: "Candidate__c",
        actionName: "view"
      }
    });
  }

  handleRefresh() {
    this.polls = 0;
    this.pollDelay = FIRST_DELAY_MS;
    this.refresh();
  }

  get hasRows() {
    return this.rows.length > 0;
  }

  get hasOutcomes() {
    return this.outcomes.length > 0;
  }

  get pendingCount() {
    return this.rows.filter((row) => row.pending).length;
  }

  get progressLabel() {
    if (!this.loaded) {
      return "";
    }
    const total = this.rows.length;
    if (total === 0) {
      return "No CVs uploaded for this opening yet.";
    }
    const pending = this.pendingCount;
    return pending
      ? `${pending} of ${cvs(total)} still processing…`
      : `${cvs(total)}, none still processing.`;
  }
}

function cvs(count) {
  return `${count} ${count === 1 ? "CV" : "CVs"}`;
}

function messageOf(error) {
  if (error && error.body && error.body.message) {
    return error.body.message;
  }
  return (error && error.message) || "Something went wrong.";
}
