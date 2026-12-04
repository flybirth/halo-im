abstract interface class RealtimeSocket {
  Stream<dynamic> get messages;
  void send(String message);
  Future<void> close();
}

typedef RealtimeSocketFactory = Future<RealtimeSocket> Function(Uri uri);
