part of 'database_helper.dart';

abstract final class _CaseReportQueries {
  static const tableCases = DatabaseHelper.tableCases;
  static Future<DashboardSummary> getDashboardSummary(DatabaseExecutor db) async {
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN ${CaseRegisterTools.hearingReviewSql()}
            AND date(next_date, '+0 days') = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date, '+0 days') IS NULL OR date(next_date, '+0 days') != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN ${CaseRegisterTools.hearingReviewSql()} AND date(next_date, '+0 days') = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN ${CaseRegisterTools.hearingReviewSql()} AND date(next_date, '+0 days') = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date, '+0 days') = next_date AND next_date = ? AND ${CaseRegisterTools.hearingReviewSql()}",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date, '+0 days') = next_date AND next_date > ? AND next_date <= ? AND ${CaseRegisterTools.hearingReviewSql()}",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  static const groupedColumns = [
    'court_name', 'case_stage', 'file_category', 'year',
    'disposal_status', 'custody_status', 'summon_status',
    'prosecution_officer',
  ];

  static Future<List<StatItem>> getGroupedCounts(DatabaseExecutor db, String column) async {
    if (!groupedColumns.contains(column) && column != 'suchna_tag') {
      throw ArgumentError.value(column, 'column');
    }
    final labelExpr = column == 'year'
        ? 'CAST(year AS TEXT)'
        : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
    final orderBy = column == 'year' ? 'year DESC' : 'total DESC, label ASC';
    final rows = await db.rawQuery(
      'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
    );
    return rows
        .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
        .toList();
  }

  static Future<List<int>> getDistinctYears(DatabaseExecutor db) async {
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

}
