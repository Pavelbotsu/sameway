import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:sameway/core/api_client.dart';
import 'package:sameway/core/token_storage.dart';
import 'package:sameway/core/websocket_client.dart';
import 'package:sameway/features/driver/driver_provider.dart';
import 'package:sameway/features/driver/driver_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _request(String id, String status) => {
      'id': id,
      'driver_id': 'd1',
      'passenger_id': 'p-$id',
      'pickup_lat': 50.06,
      'pickup_lng': 19.94,
      'status': status,
      'passenger_name': 'Olena',
    };

/// Runs [body] against canned responses: `routes` maps "METHOD /path" to
/// (status, json). Unknown paths answer 404.
Future<void> _withServer(
  Map<String, (int, Object)> routes,
  Future<void> Function() body, {
  List<String>? calls,
}) =>
    http.runWithClient(body, () => MockClient((req) async {
          final key = '${req.method} ${req.url.path}';
          calls?.add(key);
          final hit = routes[key];
          if (hit == null) return http.Response('{"error":"not found"}', 404);
          return http.Response(jsonEncode(hit.$2), hit.$1);
        }));

DriverProvider _provider() =>
    DriverProvider(DriverRepository(ApiClient(TokenStorage())), WebSocketClient());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({'jwt': 'tok'}));

  group('driver actions report their failure instead of swallowing it', () {
    const stale = (409, {'error': 'request not pending'});

    test('accept / decline', () async {
      final p = _provider();
      await _withServer({'POST /driver/respond': stale, 'GET /driver/requests': (200, [])},
          () async {
        await expectLater(p.respondToRequest('r1', accepted: true),
            throwsA(isA<ApiException>()));
      });
      expect(p.acceptedRequestId, isNull, reason: 'nothing accepted on failure');
      p.dispose();
    });

    test('cancel keeps the accepted ride when the server refuses', () async {
      final p = _provider()..acceptedRequestId = 'r1';
      await _withServer({
        'DELETE /driver/ride/r1': (400, {'error': 'ride not found or already cancelled'}),
        'GET /driver/requests': (200, []),
      }, () async {
        await expectLater(p.cancelRide('r1'), throwsA(isA<ApiException>()));
      });
      expect(p.acceptedRequestId, 'r1');
      p.dispose();
    });

    test('drop-off', () async {
      final p = _provider();
      await _withServer({
        'POST /driver/dropoff/r1': (409, {'error': 'x', 'code': 'not_picked_up'}),
      }, () async {
        await expectLater(p.dropoff('r1'), throwsA(isA<ApiException>()));
      });
      p.dispose();
    });

    test('ending the route keeps it when the server refuses', () async {
      final p = _provider()
        ..activeRoute = RouteResult.restored(routeWkt: 'LINESTRING(0 0,1 1)', distanceKm: 3);
      await _withServer({'PUT /driver/status': (500, {'error': 'db error'})}, () async {
        await expectLater(p.completeRide(3), throwsA(isA<ApiException>()));
      });
      expect(p.activeRoute, isNotNull);
      p.dispose();
    });

    test('deleting the route keeps it on failure, clears it on success', () async {
      final p = _provider()
        ..activeRoute = RouteResult.restored(routeWkt: 'LINESTRING(0 0,1 1)', distanceKm: 3)
        ..destinationPos = const LatLng(50, 20);
      await _withServer({'DELETE /driver/route': (500, {'error': 'db error'})}, () async {
        await expectLater(p.deleteRoute(), throwsA(isA<ApiException>()));
      });
      expect(p.activeRoute, isNotNull);

      await _withServer({'DELETE /driver/route': (200, {'ok': true})}, () async {
        await p.deleteRoute();
      });
      expect(p.activeRoute, isNull);
      expect(p.destinationPos, isNull);
      p.dispose();
    });
  });

  group('restoreActiveRoute', () {
    test('brings back a live route and the accepted passenger', () async {
      final p = _provider();
      await _withServer({
        'GET /v1/driver/route': (200, {
          'route': {
            'route_wkt': 'LINESTRING(19.95 50.06,19.92 50.06)',
            'distance_km': 4.7,
            'destination_lat': 50.0647,
            'destination_lng': 19.918,
            'corridor_km': 3.0,
            'seats': 3,
            'seats_taken': 1,
            'status': 'looking',
          }
        }),
        'GET /driver/requests': (200, [_request('r1', 'pending'), _request('r2', 'accepted')]),
      }, () async {
        await p.restoreActiveRoute();
      });
      expect(p.activeRoute, isNotNull);
      expect(p.activeRoute!.distanceKm, 4.7);
      expect(p.destinationPos, const LatLng(50.0647, 19.918));
      expect(p.requests, hasLength(2));
      expect(p.acceptedRequestId, 'r2');
      expect(p.acceptedPassengerName, 'Olena');
      p.dispose();
    });

    test('changes nothing when the server has no route', () async {
      final p = _provider();
      final calls = <String>[];
      await _withServer({'GET /v1/driver/route': (200, {'route': null})}, () async {
        await p.restoreActiveRoute();
      }, calls: calls);
      expect(p.activeRoute, isNull);
      expect(calls, ['GET /v1/driver/route'], reason: 'no requests fetch');
      p.dispose();
    });

    test('is quiet when the call fails, and skipped when a route is shown', () async {
      final p = _provider();
      await _withServer({}, () async {
        await p.restoreActiveRoute(); // 404 → only logged
      });
      expect(p.activeRoute, isNull);

      p.activeRoute = RouteResult.restored(routeWkt: 'LINESTRING(0 0,1 1)', distanceKm: 1);
      final calls = <String>[];
      await _withServer({}, () async {
        await p.restoreActiveRoute();
      }, calls: calls);
      expect(calls, isEmpty);
      p.dispose();
    });
  });
}
