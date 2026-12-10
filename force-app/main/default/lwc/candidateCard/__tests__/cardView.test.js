import { buildView, duration, numberedLines } from "../cardView";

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
      value: "ana@example.com",
      status: "EXTRACTED",
      ref: 2,
      verified: true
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
  summary: { value: "Developer building Apex services.", status: "INFERRED" },
  experience: [
    {
      title: "Developer",
      company: "Acme",
      startRaw: "2020",
      endRaw: "Present",
      months: 30,
      precision: "YEAR",
      lineStart: 3,
      lineEnd: 5,
      verified: true,
      skills: ["Apex"],
      highlights: [{ value: "Built Apex services", ref: 4, verified: true }]
    }
  ],
  totalExperience: {
    computedYears: 2.5,
    status: "CONFLICTING",
    claimed: { value: "5+ years", ref: 2 }
  },
  skills: [
    {
      name: "Apex",
      strength: "IN_ROLE",
      ref: 4,
      quote: "Built Apex services",
      verified: true
    },
    { name: "SOQL", strength: "LISTED_ONLY", ref: 7, verified: true },
    { name: "Kubernetes", strength: "LISTED_ONLY", verified: false },
    {
      name: "Lightning Web Components",
      strength: "LEARNING",
      ref: 8,
      verified: true
    }
  ],
  education: [],
  certifications: [],
  languages: [],
  dataQuality: {
    completenessPct: 78,
    confidence: "Medium",
    verificationRate: 0.9,
    needsReview: false,
    reviewReasons: [],
    issues: [
      { type: "GAP_NOTE", severity: "INFO", message: "Gap." },
      {
        type: "CONFLICT",
        severity: "WARNING",
        message: "Claim differs.",
        refs: [2]
      }
    ]
  },
  provenance: { fileName: "ana.pdf" }
};

describe("cardView", () => {
  it("labels values by status and marks unverified ones", () => {
    const view = buildView(JSON.stringify(CARD));
    const byLabel = Object.fromEntries(view.profile.map((f) => [f.label, f]));

    expect(byLabel.Name.verified).toBe(true);
    expect(byLabel.Phone.missing).toBe(true);
    expect(byLabel.Phone.value).toBe("Not stated in the CV");
    expect(byLabel.Location.badge.label).toBe("Unverified");
    expect(view.experience.badge.label).toBe("Conflicting");
    expect(view.experience.claimed).toContain("5+ years");
  });

  it("groups skills by evidence strength and sorts issues by severity", () => {
    const view = buildView(JSON.stringify(CARD));

    expect(view.skillGroups.map((g) => g.key)).toEqual([
      "IN_ROLE",
      "LISTED_ONLY",
      "LEARNING"
    ]);
    const listed = view.skillGroups[1].skills;
    expect(listed.find((s) => s.name === "Kubernetes").unverified).toBe(true);
    expect(view.issues[0].type).toBe("Conflict");
    expect(view.issues[0].refs).toBe("line 2");
    expect(view.experience.roles[0].inferred).toBe(true);
    expect(view.experience.roles[0].duration).toBe("2 yrs 6 mos");
  });

  it("rejects JSON that is not a card", () => {
    expect(() => buildView('{"foo": 1}')).toThrow();
    expect(() => buildView("not json")).toThrow();
  });

  it("formats durations and numbers lines", () => {
    expect(duration(12)).toBe("1 yr");
    expect(duration(0)).toBe("0 mos");
    expect(duration(null)).toBe("Duration unknown");
    expect(numberedLines("a\nb")).toEqual([
      { key: "l1", number: 1, text: "a" },
      { key: "l2", number: 2, text: "b" }
    ]);
    expect(numberedLines(null)).toEqual([]);
  });
});
