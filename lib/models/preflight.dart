/// Status of a single preflight checklist item (ONB-6).
class PreflightStatus {
  static const String pending = 'pending';
  static const String running = 'running';
  static const String pass = 'pass';
  static const String warn = 'warn';
  static const String fail = 'fail';
}

/// One row of the onboarding "Connection Test" checklist.
class PreflightCheck {
  final String id;
  final String title;
  final String status;
  final String detail;
  final String? hint;

  const PreflightCheck({
    required this.id,
    required this.title,
    this.status = PreflightStatus.pending,
    this.detail = '',
    this.hint,
  });

  PreflightCheck copyWith({String? status, String? detail, String? hint}) {
    return PreflightCheck(
      id: id,
      title: title,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      hint: hint ?? this.hint,
    );
  }

  static PreflightCheck pass(String id, String title, String detail) =>
      PreflightCheck(id: id, title: title, status: PreflightStatus.pass, detail: detail);

  static PreflightCheck warn(String id, String title, String detail, {String? hint}) =>
      PreflightCheck(id: id, title: title, status: PreflightStatus.warn, detail: detail, hint: hint);

  static PreflightCheck fail(String id, String title, String detail, {String? hint}) =>
      PreflightCheck(id: id, title: title, status: PreflightStatus.fail, detail: detail, hint: hint);

  bool get isFailure => status == PreflightStatus.fail;
  bool get isWarning => status == PreflightStatus.warn;
  bool get isPassing => status == PreflightStatus.pass;
}
