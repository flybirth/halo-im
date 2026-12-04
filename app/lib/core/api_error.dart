class ApiError implements Exception {
  const ApiError(
    this.message, {
    this.code,
    this.statusCode,
    this.retryable = false,
    this.msgKey,
  });
  final String message;
  final int? code;
  final int? statusCode;

  /// Explicit transport classification, not an instruction to retry writes.
  /// Callers may opt in only for idempotent operations with a bounded budget.
  final bool retryable;
  final String? msgKey;
  bool get unauthorized => code == 401 || statusCode == 401;
  @override
  String toString() => message;
}
