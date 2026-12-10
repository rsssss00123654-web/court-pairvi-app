/// Optional, person-local details. Empty means not recorded, never inferred.
class PersonDetails {
  final String relationship, relativeName, residence, policeStation, district;
  const PersonDetails({this.relationship = '', this.relativeName = '',
    this.residence = '', this.policeStation = '', this.district = ''});

  static const labels = <String, String>{
    'relationship': 'संबंध (पुत्र / पुत्री / पत्नी आदि)',
    'relative_name': 'संबंधित व्यक्ति का नाम',
    'residence': 'निवास / पता',
    'person_police_station': 'व्यक्ति का थाना',
    'person_district': 'व्यक्ति का जनपद',
  };

  factory PersonDetails.fromMap(Map<String, dynamic> row) => PersonDetails(
    relationship: (row['relationship'] ?? '').toString(),
    relativeName: (row['relative_name'] ?? '').toString(),
    residence: (row['residence'] ?? '').toString(),
    policeStation: (row['person_police_station'] ?? '').toString(),
    district: (row['person_district'] ?? '').toString(),
  );

  Map<String, String> toMap() => {
    'relationship': relationship.trim(),
    'relative_name': relativeName.trim(),
    'residence': residence.trim(),
    'person_police_station': policeStation.trim(),
    'person_district': district.trim(),
  };

  bool get isEmpty => toMap().values.every((v) => v.isEmpty);
  String get summary => toMap().entries.where((e) => e.value.isNotEmpty)
      .map((e) => '${labels[e.key]}: ${e.value}').join('\n');
}
