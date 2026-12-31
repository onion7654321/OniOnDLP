// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oniondlp/input_fields.dart';

void main() {
  testWidgets('settings save on blur and do not submit an unchanged hint',
      (tester) async {
    final saved = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          SettingsTextField(
            initialValue: '',
            hintText: 'Auto-detect (/opt/homebrew/bin)',
            onSubmit: saved.add,
          ),
          TextButton(onPressed: () {}, child: const Text('Other')),
        ]),
      ),
    ));
    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.tap(find.text('Other'));
    await tester.pump();
    expect(saved, isEmpty);
    await tester.enterText(field, '/custom/ffmpeg/bin');
    await tester.tap(find.text('Other'));
    await tester.pump();
    expect(saved, ['/custom/ffmpeg/bin']);
    // Enter followed by blur must not submit twice.
    await tester.tap(field);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(saved, ['/custom/ffmpeg/bin']);
  });

  testWidgets('dirty settings survive a tab switch', (tester) async {
    final saved = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsTextField(initialValue: '1', onSubmit: saved.add),
      ),
    ));
    await tester.enterText(find.byType(TextField), '4');
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.pump();
    expect(saved, ['4']);
  });

  testWidgets('cut field reflects external timestamp updates', (tester) async {
    Widget app(String value) => MaterialApp(
      home: Scaffold(
        body: CutTextField(
          key: const ValueKey('start'),
          value: value,
          enabled: true,
          hintText: 'Start',
          onChanged: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(app('00:00:10'));
    expect(find.text('00:00:10'), findsOneWidget);
    await tester.pumpWidget(app('00:01:25'));
    expect(find.text('00:01:25'), findsOneWidget);
    expect(find.text('00:00:10'), findsNothing);
  });
}
