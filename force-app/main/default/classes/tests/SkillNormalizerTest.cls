@IsTest
private class SkillNormalizerTest {
  private static SkillNormalizer normalizer() {
    return new SkillNormalizer(
      new List<SkillNormalizer.Alias>{
        new SkillNormalizer.Alias('LWC', 'Lightning Web Components', null),
        new SkillNormalizer.Alias(
          'Lightning Web Component',
          'Lightning Web Components',
          ''
        ),
        new SkillNormalizer.Alias('GitHub Actions', 'GitHub Actions', 'CI/CD'),
        new SkillNormalizer.Alias('Continuous Integration', 'CI/CD', null),
        new SkillNormalizer.Alias(
          'HubSpot',
          'HubSpot',
          'Marketing Automation; CRM'
        ),
        new SkillNormalizer.Alias(
          'Marketing Automation',
          'Marketing Automation',
          'Digital Marketing'
        ),
        new SkillNormalizer.Alias(null, 'Ignored', null),
        new SkillNormalizer.Alias('Ignored', ' ', null)
      }
    );
  }

  @IsTest
  static void aliasesMapToCanonicalNames() {
    SkillNormalizer n = normalizer();

    Assert.areEqual('Lightning Web Components', n.canonical('lwc'));
    Assert.areEqual(
      'Lightning Web Components',
      n.canonical(' Lightning  Web Component. ')
    );
    Assert.areEqual('Lightning Web Components', n.canonical('LWC (advanced)'));
    Assert.areEqual(
      'Kotlin',
      n.canonical('Kotlin'),
      'Unknown skills are kept as written'
    );
    Assert.isNull(n.canonical('  '));
    Assert.areEqual(
      'Ignored',
      n.canonical('Ignored'),
      'Rows without alias or canonical are skipped'
    );
  }

  @IsTest
  static void implicationsAreTransitive() {
    SkillNormalizer n = normalizer();

    Assert.areEqual(
      new Set<String>{ 'ci/cd' },
      n.impliedKeys('GitHub Actions')
    );
    Assert.areEqual(
      new Set<String>{ 'marketing automation', 'crm', 'digital marketing' },
      n.impliedKeys('HubSpot')
    );
    Assert.isTrue(n.impliedKeys('Kotlin').isEmpty());
  }

  @IsTest
  static void searchTermsIncludeAliasesAndImplyingSkills() {
    SkillNormalizer n = normalizer();

    Set<String> ciCd = n.searchTerms('CI/CD');
    Assert.isTrue(
      ciCd.containsAll(
        new Set<String>{ 'CI/CD', 'Continuous Integration', 'GitHub Actions' }
      ),
      String.valueOf(ciCd)
    );
    Set<String> digital = n.searchTerms('Digital Marketing');
    Assert.isTrue(
      digital.contains('HubSpot'),
      'Implied through Marketing Automation: ' + digital
    );
    Assert.isTrue(n.searchTerms('Lightning Web Components').contains('LWC'));
  }

  @IsTest
  static void qualifiersAndKeys() {
    Assert.areEqual('basic', SkillNormalizer.qualifier('Apex (basic)'));
    Assert.isNull(SkillNormalizer.qualifier('Apex'));
    Assert.isNull(SkillNormalizer.qualifier(null));
    Assert.areEqual('Apex', SkillNormalizer.stripQualifier('Apex (basic).'));
    Assert.isNull(SkillNormalizer.stripQualifier(''));
    Assert.areEqual('ci-cd tools', SkillNormalizer.key(' CI–CD   Tools '));
    Assert.areEqual('', SkillNormalizer.key(null));
  }

  @IsTest
  static void customMetadataAliasesAreLoaded() {
    SkillNormalizer n = SkillNormalizer.get();

    Assert.areEqual('Lightning Web Components', n.canonical('LWC'));
    Assert.isTrue(n.impliedKeys('GitHub Actions').contains('ci/cd'));
    Assert.areEqual(n, SkillNormalizer.get(), 'Cached per transaction');
  }

  @IsTest
  static void testAliasesReplaceTheMetadata() {
    SkillNormalizer.useForTest(
      new List<SkillNormalizer.Alias>{
        new SkillNormalizer.Alias('K8s', 'Kubernetes', null)
      }
    );

    Assert.areEqual('Kubernetes', SkillNormalizer.get().canonical('k8s'));
    Assert.areEqual('LWC', SkillNormalizer.get().canonical('LWC'));
  }
}
