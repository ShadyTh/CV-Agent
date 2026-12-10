// Seeds the four demo job openings used with the sample CVs in data/sample-cvs.
// Idempotent: openings that already exist (matched by title) are left untouched.
//
//   sf apex run --file scripts/apex/seed-demo.apex --target-org cv-agent
//
// B2C Commerce Developer is deliberately a role none of the sample CVs fits, to demo the
// "no strong match" path. Additional criteria are free text: the deterministic rubric reports
// them as "not assessed".

List<Job_Opening__c> openings = new List<Job_Opening__c>{
    new Job_Opening__c(
        Name = 'Senior Salesforce Developer',
        Department__c = 'Engineering',
        Location__c = 'Remote (EU)',
        Seniority__c = 'Senior',
        Status__c = 'Open',
        Must_Have_Skills__c = 'Apex\nLightning Web Components\nSOQL\nCI/CD',
        Nice_To_Have_Skills__c = 'Agentforce\nTeam Leadership',
        Min_Years_Experience__c = 5,
        Required_Education_Level__c = 'Bachelor',
        Description__c = 'Build and maintain Apex services and Lightning Web Components for our customer and partner portals, '
            + 'and own the CI/CD pipeline for the Salesforce org.'
    ),
    new Job_Opening__c(
        Name = 'Agentforce Architect',
        Department__c = 'Architecture',
        Location__c = 'Singapore or remote (APAC)',
        Seniority__c = 'Principal',
        Status__c = 'Open',
        Must_Have_Skills__c = 'Agentforce\nData Cloud\nIntegration Architecture\nApex',
        Nice_To_Have_Skills__c = 'Prompt Builder\nMuleSoft',
        Min_Years_Experience__c = 8,
        Required_Education_Level__c = 'Bachelor',
        Additional_Criteria__c = 'Has presented architecture decisions to executive stakeholders.',
        Description__c = 'Lead the design of Agentforce agents and the data and integration architecture behind them.'
    ),
    new Job_Opening__c(
        Name = 'B2C Commerce Developer',
        Department__c = 'Digital Commerce',
        Location__c = 'London, United Kingdom',
        Seniority__c = 'Mid-Level',
        Status__c = 'Open',
        Must_Have_Skills__c = 'B2C Commerce\nSFRA\nISML\nJavaScript',
        Nice_To_Have_Skills__c = 'Node.js',
        Min_Years_Experience__c = 3,
        Additional_Criteria__c = 'Experience with headless storefronts (PWA Kit) is a plus.',
        Description__c = 'Build storefront features on Salesforce B2C Commerce using SFRA cartridges and ISML templates.'
    ),
    new Job_Opening__c(
        Name = 'Marketing Operations Manager',
        Department__c = 'Marketing',
        Location__c = 'Berlin, Germany',
        Seniority__c = 'Lead',
        Status__c = 'Open',
        Must_Have_Skills__c = 'Marketing Automation\nCampaign Analytics\nCRM',
        Nice_To_Have_Skills__c = 'Budget Management\nStakeholder Management',
        Min_Years_Experience__c = 5,
        Required_Education_Level__c = 'Bachelor',
        Additional_Criteria__c = 'Has owned an annual marketing budget above EUR 1M.',
        Description__c = 'Own the marketing automation stack, campaign reporting and the hand-off of leads to sales.'
    )
};

Set<String> titles = new Set<String>();
for (Job_Opening__c opening : openings) {
    titles.add(opening.Name);
}
Set<String> existing = new Set<String>();
for (Job_Opening__c opening : [SELECT Name FROM Job_Opening__c WHERE Name IN :titles WITH USER_MODE]) {
    existing.add(opening.Name);
}

List<Job_Opening__c> toInsert = new List<Job_Opening__c>();
for (Job_Opening__c opening : openings) {
    if (!existing.contains(opening.Name)) {
        toInsert.add(opening);
    }
}
insert as user toInsert;
System.debug(LoggingLevel.INFO, 'Seeded ' + toInsert.size() + ' opening(s); ' + existing.size() + ' already existed.');
