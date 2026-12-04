import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';

import 'support/fakes.dart';

void main() {
  for (final type in DioExceptionType.values) {
    test(
      'transport classification $type never automatically resends a request',
      () async {
        final f = ApiFixture(
          (request) => throw DioException(requestOptions: request, type: type),
        );
        await f.vault.save(session());
        final transient = const {
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.connectionError,
        }.contains(type);
        await expectLater(
          f.api.post('/front/api/live/test', {}),
          throwsA(
            isA<ApiError>().having(
              (e) => e.retryable,
              'explicit retry classification',
              transient,
            ),
          ),
        );
        expect(f.adapter.requests, hasLength(1));
      },
    );
  }
}
