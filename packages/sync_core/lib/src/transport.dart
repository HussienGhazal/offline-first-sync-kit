import 'models.dart';

class SyncNetworkException implements Exception {
  SyncNetworkException(this.message);
  final String message;

  @override
  String toString() => 'SyncNetworkException: $message';
}

abstract class SyncTransport {
  Future<List<PushResultItem>> push(List<PendingMutation> mutations);
  Future<PullResult> pull({required int since, int limit = 100});
}
