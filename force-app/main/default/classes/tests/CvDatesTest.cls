@IsTest
private class CvDatesTest {
  private static final Date AS_OF = Date.newInstance(2026, 12, 1);

  @IsTest
  static void parsesTheCommonFormats() {
    Map<String, String> cases = new Map<String, String>{
      'June 2020' => '2020-06',
      'Sept. 2019' => '2019-09',
      'jan, 2021' => '2021-01',
      '06/2020' => '2020-06',
      '6.2020' => '2020-06',
      '2020-06' => '2020-06',
      '2020 / 6' => '2020-06',
      '  March   2018. ' => '2018-03'
    };
    for (String raw : cases.keySet()) {
      CvDates.YearMonth parsed = CvDates.parse(raw, false, AS_OF);
      Assert.areEqual(cases.get(raw), parsed?.iso(), raw);
      Assert.areEqual(CvDates.PRECISION_MONTH, parsed.precision, raw);
    }
  }

  @IsTest
  static void yearOnlyDatesAreMidYearWithYearPrecision() {
    CvDates.YearMonth startMonth = CvDates.parse('2019', false, AS_OF);
    CvDates.YearMonth endMonth = CvDates.parse('2021', true, AS_OF);

    Assert.areEqual('2019-07', startMonth.iso());
    Assert.areEqual('2021-06', endMonth.iso());
    Assert.areEqual(CvDates.PRECISION_YEAR, startMonth.precision);
  }

  @IsTest
  static void presentIsOnlyAnEnd() {
    CvDates.YearMonth present = CvDates.parse('Present', true, AS_OF);

    Assert.isTrue(present.isPresent);
    Assert.areEqual('2026-12', present.iso());
    Assert.isTrue(CvDates.parse('to date', true, AS_OF).isPresent);
    Assert.isNull(CvDates.parse('Present', false, AS_OF));
  }

  @IsTest
  static void unparseableOrImplausibleDatesAreNull() {
    for (
      String raw : new List<String>{
        null,
        ' ',
        'summer',
        '13/2020',
        'Foo 2020',
        '1949',
        '2028',
        '2020-00'
      }
    ) {
      Assert.isNull(
        CvDates.parse(raw, false, AS_OF),
        'Should not parse: ' + raw
      );
    }
  }

  @IsTest
  static void spansHandleEdgeCases() {
    CvDates.Span sameYear = CvDates.toSpan(
      CvDates.parse('2020', false, AS_OF),
      CvDates.parse('2020', true, AS_OF),
      AS_OF
    );
    Assert.areEqual(
      '2020-04',
      CvDates.iso(sameYear.startIndex),
      'Same-year year-only role = Apr - Sep'
    );
    Assert.areEqual(6, sameYear.months());

    CvDates.Span capped = CvDates.toSpan(
      CvDates.parse('Jan 2026', false, AS_OF),
      CvDates.parse('2027', true, AS_OF),
      AS_OF
    );
    Assert.areEqual(
      '2026-12',
      CvDates.iso(capped.endIndex),
      'Future ends are capped at the as-of month'
    );

    Assert.isNull(
      CvDates.toSpan(
        CvDates.parse('2021-05', false, AS_OF),
        CvDates.parse('2020-01', true, AS_OF),
        AS_OF
      )
    );
    Assert.isNull(
      CvDates.toSpan(
        CvDates.parse('2027-01', false, AS_OF),
        CvDates.parse('Present', true, AS_OF),
        AS_OF
      )
    );
    Assert.isNull(
      CvDates.toSpan(null, CvDates.parse('Present', true, AS_OF), AS_OF)
    );
  }

  @IsTest
  static void mergingCountsOverlapsOnce() {
    CvDates.Span a = new CvDates.Span(index('2020-01'), index('2021-12'));
    CvDates.Span b = new CvDates.Span(index('2021-01'), index('2022-06'));
    CvDates.Span c = new CvDates.Span(index('2022-07'), index('2022-12')); // adjacent to b
    CvDates.Span d = new CvDates.Span(index('2024-01'), index('2024-12'));

    List<CvDates.Span> merged = CvDates.mergeSpans(
      new List<CvDates.Span>{ d, b, null, c, a }
    );

    Assert.areEqual(2, merged.size());
    Assert.areEqual(36, merged[0].months());
    Assert.areEqual(
      48,
      CvDates.totalMonths(new List<CvDates.Span>{ a, b, c, d })
    );
    Assert.areEqual(12, CvDates.overlapMonths(a, b));
    Assert.areEqual(0, CvDates.overlapMonths(a, d));
    Assert.areEqual(index('2020-01'), a.startIndex, 'Inputs are not modified');
  }

  @IsTest
  static void conversions() {
    Assert.isTrue(CvDates.toYears(79) == 6.6);
    Assert.isTrue(CvDates.toYears(null) == 0);
    Assert.areEqual('Mar 2023', CvDates.label(index('2023-03')));
    Assert.areEqual('2023-03', CvDates.iso(index('2023-03')));
    Assert.isNull(CvDates.indexOf('March 2023'));
    Assert.isNull(CvDates.indexOf(null));
  }

  private static Integer index(String iso) {
    return CvDates.indexOf(iso);
  }
}
