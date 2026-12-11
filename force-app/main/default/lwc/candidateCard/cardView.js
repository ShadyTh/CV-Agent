/**
 * Turns Candidate Card JSON (schema v1, written by Apex) into what the candidateCard template shows.
 * Pure functions, no Salesforce imports, so the mapping is easy to test.
 */

const STATUS = {
  EXTRACTED: { label: "Stated", badge: "" },
  INFERRED: { label: "Inferred", badge: "slds-badge_lightest" },
  MISSING: { label: "Not stated", badge: "slds-theme_warning" },
  CONFLICTING: { label: "Conflicting", badge: "slds-theme_error" }
};

const SEVERITY = {
  HIGH: { order: 0, icon: "utility:error", variant: "error", label: "High" },
  WARNING: {
    order: 1,
    icon: "utility:warning",
    variant: "warning",
    label: "Warning"
  },
  INFO: { order: 2, icon: "utility:info", variant: "", label: "Info" }
};

const ISSUE_TYPES = {
  MISSING: "Missing",
  INFERRED: "Inferred",
  CONFLICT: "Conflict",
  UNVERIFIED: "Unverified",
  OVERLAP: "Overlapping roles",
  GAP_NOTE: "Gap (never scored)",
  SUSPICIOUS_CONTENT: "Text aimed at AI tools",
  TRUNCATED: "Possibly incomplete"
};

const SKILL_GROUPS = [
  {
    key: "IN_ROLE",
    label: "Used in a role",
    description: "Evidence inside a dated role: full credit when scoring."
  },
  {
    key: "LISTED_ONLY",
    label: "Listed only",
    description: "Appears only in a skills list or summary: partial credit."
  },
  {
    key: "LEARNING",
    label: "Learning",
    description: "The CV says this is being learned: no credit."
  }
];

export const LEGEND = [
  {
    key: "stated",
    label: "Stated",
    text: "found in the CV; the quote was checked at the cited line"
  },
  {
    key: "inferred",
    label: "Inferred",
    text: "derived from imprecise data, e.g. year-only dates"
  },
  {
    key: "missing",
    label: "Not stated",
    text: "the CV does not give it; nothing is guessed"
  },
  {
    key: "conflicting",
    label: "Conflicting",
    text: "the CV contradicts itself; both values are kept"
  },
  {
    key: "unverified",
    label: "Unverified",
    text: "the AI cited text that could not be found; earns no credit"
  }
];

/**
 * @param {string} cardJson Card_JSON__c
 * @returns {object} view model
 * @throws {Error} when the JSON is not a card
 */
export function buildView(cardJson) {
  const card = JSON.parse(cardJson);
  if (!card || typeof card !== "object" || !card.dataQuality) {
    throw new Error("Not a Candidate Card");
  }
  const person = card.person || {};
  return {
    profile: [
      field("Name", person.fullName),
      field("Headline", card.headline),
      field("Current company", card.currentCompany),
      field("Location", person.location),
      field("Email", person.email),
      field("Phone", person.phone)
    ],
    links: list(person.links).map((value, i) => ({
      ...field("Link", value),
      key: `link-${i}`
    })),
    summary: card.summary && card.summary.value,
    experience: experience(card),
    skillGroups: skillGroups(card.skills),
    education: list(card.education).map((entry, i) => ({
      key: `edu-${i}`,
      degree: entry.degree,
      institution: entry.institution,
      level: entry.level
        ? `${entry.level}${entry.levelInferred ? " (inferred)" : ""}`
        : "Level unclear",
      ref: refLabel(entry.ref),
      unverified: entry.verified === false
    })),
    highestEducationLevel: card.highestEducationLevel || "Not found",
    certifications: list(card.certifications).map((value, i) => ({
      ...field("Certification", value),
      key: `cert-${i}`
    })),
    languages: list(card.languages).map((value, i) => ({
      ...field("Language", value),
      key: `lang-${i}`
    })),
    issues: issues(card.dataQuality.issues),
    quality: quality(card.dataQuality),
    provenance: card.provenance || {}
  };
}

/**
 * @param {string} text stored CV text
 * @returns {Array<{key: string, number: number, text: string}>} numbered lines, as the AI saw them
 */
export function numberedLines(text) {
  if (!text) {
    return [];
  }
  return text
    .split("\n")
    .map((line, i) => ({ key: `l${i + 1}`, number: i + 1, text: line }));
}

/**
 * @param {number} months
 * @returns {string} e.g. "2 yrs 6 mos"
 */
export function duration(months) {
  if (months === undefined || months === null) {
    return "Duration unknown";
  }
  const years = Math.floor(months / 12);
  const rest = months % 12;
  const parts = [];
  if (years) {
    parts.push(`${years} ${years === 1 ? "yr" : "yrs"}`);
  }
  if (rest || !years) {
    parts.push(`${rest} ${rest === 1 ? "mo" : "mos"}`);
  }
  return parts.join(" ");
}

function field(label, value) {
  const v = value || { status: "MISSING" };
  const unverified = v.verified === false && v.status !== "MISSING";
  const status = STATUS[v.status] || STATUS.EXTRACTED;
  let badge = null;
  if (unverified) {
    badge = {
      label: "Unverified",
      className: "ref slds-badge slds-theme_warning"
    };
  } else if (v.status && v.status !== "EXTRACTED" && v.status !== "MISSING") {
    // A missing value already reads "Not stated in the CV"; a badge would repeat it.
    badge = {
      label: status.label,
      className: `ref slds-badge ${status.badge}`
    };
  }
  return {
    key: label,
    label,
    value: v.value || (v.status === "MISSING" ? "Not stated in the CV" : ""),
    missing: v.status === "MISSING",
    verified: v.verified === true,
    badge,
    ref: refLabel(v.ref),
    quote: v.quote,
    note: v.note,
    tooltip: v.quote
      ? `${quoted(v.quote)} (${refLabel(v.ref)})`
      : refLabel(v.ref)
  };
}

function experience(card) {
  const total = card.totalExperience || {};
  const status = STATUS[total.status] || null;
  const claimed = total.claimed && total.claimed.value;
  return {
    computed:
      total.computedYears !== undefined && total.computedYears !== null
        ? `${total.computedYears} years from dated roles`
        : "Not computable from the dates given",
    claimed: claimed
      ? `CV states ${quoted(claimed)} (${refLabel(total.claimed.ref)})`
      : null,
    badge:
      status && total.status !== "EXTRACTED"
        ? { label: status.label, className: `ref slds-badge ${status.badge}` }
        : null,
    note: total.note,
    roles: list(card.experience).map((role, i) => ({
      key: `role-${i}`,
      title: role.title || "Untitled role",
      company: role.company,
      dates: `${role.startRaw || "?"} – ${role.endRaw || "?"}`,
      duration: duration(role.months),
      inferred: role.precision === "YEAR",
      unknown: role.precision === "UNKNOWN" || !role.precision,
      lines: role.lineStart
        ? `Lines ${role.lineStart}–${role.lineEnd || role.lineStart}`
        : "",
      unverified: role.verified === false,
      skills: list(role.skills).map((name) => ({ key: name, name })),
      highlights: list(role.highlights).map((h, j) => ({
        key: `h-${i}-${j}`,
        text: h.value,
        ref: refLabel(h.ref),
        unverified: h.verified === false
      }))
    }))
  };
}

function skillGroups(skills) {
  return SKILL_GROUPS.map((group) => {
    const members = list(skills)
      .filter((skill) => skill.strength === group.key)
      .map((skill, i) => ({
        key: `${group.key}-${i}`,
        name: skill.qualifier
          ? `${skill.name} (${skill.qualifier})`
          : skill.name,
        unverified: skill.verified === false,
        className:
          skill.verified === false ? "skill skill_unverified" : "skill",
        tooltip:
          skill.verified === false
            ? "The cited text was not found in the CV: no credit"
            : `${skill.quote ? `${quoted(skill.quote)} ` : ""}(${refLabel(skill.ref)})`
      }));
    return { ...group, skills: members, empty: members.length === 0 };
  }).filter((group) => !group.empty);
}

function issues(raw) {
  return list(raw)
    .map((issue, i) => {
      const severity = SEVERITY[issue.severity] || SEVERITY.INFO;
      return {
        key: `issue-${i}`,
        order: severity.order,
        icon: severity.icon,
        variant: severity.variant,
        severity: severity.label,
        type: ISSUE_TYPES[issue.type] || issue.type,
        message: issue.message,
        refs: refsLabel(list(issue.refs))
      };
    })
    .sort((a, b) => a.order - b.order);
}

function quality(dq) {
  return {
    completeness: dq.completenessPct,
    confidence: dq.confidence,
    verifiedPct:
      dq.verificationRate !== undefined && dq.verificationRate !== null
        ? Math.round(dq.verificationRate * 100)
        : null,
    suspicious: dq.hasSuspiciousContent === true,
    needsReview: dq.needsReview === true,
    reviewReasons: list(dq.reviewReasons).map((text, i) => ({
      key: `r-${i}`,
      text
    }))
  };
}

function refsLabel(refs) {
  if (refs.length === 0) {
    return "";
  }
  return `${refs.length === 1 ? "line" : "lines"} ${refs.join(", ")}`;
}

function refLabel(ref) {
  return ref ? `line ${ref}` : "no line reference";
}

// Escaped: Code Analyzer's duplicate-code scanner can't read curly quotes in JavaScript source.
function quoted(text) {
  return `\u201c${text}\u201d`;
}

function list(value) {
  return Array.isArray(value) ? value : [];
}
