part of 'case_form_screen.dart';

class _AccusedDraft {
  final TextEditingController nameCtrl;
  String custody;
  PersonDetails details;
  OcrSourceSelection? ocrSource;
  _AccusedDraft({String name = '', this.ocrSource, this.custody = '', this.details = const PersonDetails()})
      : nameCtrl = TextEditingController(text: details.combined(name));
}

class _WitnessDraft {
  final int? id;
  final TextEditingController nameCtrl;
  final TextEditingController roleCtrl;
  final TextEditingController phoneCtrl;
  String examStatus;
  String summonStatus;
  PersonDetails details;
  OcrSourceSelection? ocrSource;
  _WitnessDraft({
    this.id,
    this.ocrSource,
    this.details = const PersonDetails(),
    String name = '',
    String role = 'PW',
    String phone = '',
    this.examStatus = 'अपरीक्षित',
    this.summonStatus = 'लंबित',
  })  : nameCtrl = TextEditingController(text: details.combined(name)),
        roleCtrl = TextEditingController(text: role),
        phoneCtrl = TextEditingController(text: phone);
}

typedef CaseFormRelatedData = ({
  List<AccusedItem> accused,
  List<WitnessItem> witnesses,
  List<AttachmentItem> attachments,
});

/// Read dependencies are injectable for UI regression tests. Production uses
/// the existing encrypted database and image picker; writes are unchanged.
class CaseFormReadAccess {
  const CaseFormReadAccess({
    required this.related,
    required this.pendingAttachments,
    required this.lostCamera,
    this.lookupCnr,
    this.learningStore,
  });
  final Future<CaseFormRelatedData> Function(int) related;
  final Future<List<Map<String, Object?>>> Function() pendingAttachments;
  final Future<LostDataResponse> Function() lostCamera;
  final Future<CnrCaseImport?> Function(String)? lookupCnr;
  final SecureValueStore? learningStore;
}
