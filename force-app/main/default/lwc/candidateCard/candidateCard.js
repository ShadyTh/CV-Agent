import { LightningElement, api } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import getCard from "@salesforce/apex/CandidateCardController.getCard";
import retry from "@salesforce/apex/CvIntakeController.retry";
import { buildView, numberedLines, LEGEND } from "./cardView";

const PENDING = new Set(["Queued", "Processing"]);
const FIRST_DELAY_MS = 3000;
const MAX_DELAY_MS = 15000;
const MAX_POLLS = 120;

const STATUS_BADGES = {
  Queued: "slds-badge_lightest",
  Processing: "slds-badge_lightest",
  Ready: "slds-theme_success",
  "Needs Review": "slds-theme_warning",
  Failed: "slds-theme_error"
};

/**
 * Candidate Card on the Candidate record page: what the CV says, how sure we are, and where each fact is in the CV.
 */
export default class CandidateCard extends NavigationMixin(LightningElement) {
  @api recordId;

  data;
  view;
  lines = [];
  error;
  cardError;
  loading = true;
  retrying = false;
  showText = false;
  showLegend = false;
  legend = LEGEND;
  announcement = "";

  pollTimer;
  pollDelay = FIRST_DELAY_MS;
  polls = 0;

  connectedCallback() {
    this.load();
  }

  disconnectedCallback() {
    this.stopPolling();
  }

  async load() {
    try {
      const data = await getCard({ candidateId: this.recordId });
      const wasPending = this.isPending;
      this.data = data;
      if (wasPending && !PENDING.has(data.status)) {
        this.announcement = `Processing finished: ${data.status}.`;
      }
      this.error = undefined;
      this.buildCard();
      if (PENDING.has(data.status)) {
        this.schedulePoll();
      } else {
        this.stopPolling();
      }
    } catch (e) {
      this.error = messageOf(e);
    } finally {
      this.loading = false;
    }
  }

  buildCard() {
    this.view = undefined;
    this.cardError = undefined;
    this.lines = numberedLines(this.data.cvText);
    if (!this.data.cardJson) {
      return;
    }
    try {
      this.view = buildView(this.data.cardJson);
    } catch {
      this.cardError =
        "The Candidate Card could not be displayed. Open the original CV, or process the CV again.";
    }
  }

  schedulePoll() {
    this.stopPolling();
    if (this.polls >= MAX_POLLS) {
      return;
    }
    // Polling is the simplest reliable way to follow an async job from a record page.
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    this.pollTimer = setTimeout(() => {
      this.polls += 1;
      this.pollDelay = Math.min(Math.round(this.pollDelay * 1.5), MAX_DELAY_MS);
      this.load();
    }, this.pollDelay);
  }

  stopPolling() {
    if (this.pollTimer) {
      clearTimeout(this.pollTimer);
      this.pollTimer = undefined;
    }
  }

  async handleRetry() {
    this.retrying = true;
    this.announcement = "";
    try {
      await retry({ candidateId: this.recordId });
      this.polls = 0;
      this.pollDelay = FIRST_DELAY_MS;
      this.dispatchEvent(
        new ShowToastEvent({
          title: "CV queued",
          message: "The CV will be read again.",
          variant: "success"
        })
      );
      await this.load();
    } catch (e) {
      this.dispatchEvent(
        new ShowToastEvent({
          title: "Could not process again",
          message: messageOf(e),
          variant: "error"
        })
      );
    } finally {
      this.retrying = false;
    }
  }

  handleOpenFile() {
    this[NavigationMixin.Navigate]({
      type: "standard__namedPage",
      attributes: { pageName: "filePreview" },
      state: { selectedRecordId: this.data.sourceDocumentId }
    });
  }

  toggleText() {
    this.showText = !this.showText;
  }

  toggleLegend() {
    this.showLegend = !this.showLegend;
  }

  get isPending() {
    return this.data && PENDING.has(this.data.status);
  }

  get isFailed() {
    return this.data && this.data.status === "Failed";
  }

  get statusClass() {
    return `slds-badge ${STATUS_BADGES[this.data.status] || ""}`;
  }

  get hasFile() {
    return this.data && this.data.sourceDocumentId;
  }

  get textSourceLabel() {
    if (!this.data || !this.data.textSource) {
      return null;
    }
    return this.data.textSource === "LLM Transcription"
      ? "Text transcribed from the PDF by AI"
      : "Text read from the file without AI";
  }

  get showRetry() {
    return this.data && this.data.canRetry && !this.isPending;
  }

  get hasIssues() {
    return this.view && this.view.issues.length > 0;
  }

  get hasLines() {
    return this.lines.length > 0;
  }

  get textToggleLabel() {
    return this.showText
      ? "Hide CV text"
      : `Show CV text (${this.lines.length} lines)`;
  }

  get textExpanded() {
    return String(this.showText);
  }

  get legendExpanded() {
    return String(this.showLegend);
  }

  get legendToggleLabel() {
    return this.showLegend ? "Hide legend" : "What do the labels mean?";
  }

  get qualityClass() {
    const confidence = this.view && this.view.quality.confidence;
    return confidence === "Low"
      ? "slds-badge slds-theme_warning"
      : "slds-badge";
  }
}

function messageOf(error) {
  if (error && error.body && error.body.message) {
    return error.body.message;
  }
  return (error && error.message) || "Something went wrong.";
}
