import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sameway/core/api_client.dart';
import 'package:sameway/core/error_handling.dart';
import 'package:sameway/l10n/l10n.dart';

/// A button that runs [action] through runShowingErrors, like the driver
/// panel's accept / cancel / drop-off / end-route buttons.
Widget _app(Future<void> Function() action) => MaterialApp(
      locale: const Locale('uk'),
      localizationsDelegates: const [
        L10nFallbackDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en'), Locale('uk'), Locale('pl')],
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => runShowingErrors(context, action),
            child: const Text('go'), // l10n-ignore: test widget
          ),
        ),
      ),
    );

void main() {
  setUp(() => genericErrorSink = (_) {});

  testWidgets('a failing driver action shows the mapped error', (tester) async {
    await tester.pumpWidget(_app(() async =>
        throw const ApiException('request not pending', statusCode: 409)));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    final l = lookupL10n(const Locale('uk'));
    expect(find.text(l.err_rideChanged), findsOneWidget);
  });

  testWidgets('a successful action shows nothing', (tester) async {
    await tester.pumpWidget(_app(() async {}));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
