// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentelemetry_session_replay/opentelemetry_session_replay.dart';

List<ReplayWireframe> walk(WidgetTester tester, [ReplayWalker? walker]) {
  final RenderView view = tester.binding.renderViews.first;
  return (walker ?? ReplayWalker()).walk(tester.binding.rootElement!, view);
}

Iterable<ReplayWireframe> texts(List<ReplayWireframe> wireframes) =>
    wireframes.where((ReplayWireframe w) => w.kind == ReplayWireframeKind.text);

String? valueOf(ReplayWireframe w) => w.text?.value;

Widget app(Widget home) => MediaQuery(
      data: const MediaQueryData(size: Size(400, 800)),
      child: Directionality(textDirection: TextDirection.ltr, child: home),
    );

void main() {
  setUp(() {});

  testWidgets('draws coloured boxes, decorations and text in paint order and view points', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(Stack(children: <Widget>[
      const Positioned.fill(child: ColoredBox(color: Color(0xFF102030))),
      Positioned(
        left: 20,
        top: 40,
        width: 200,
        height: 100,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x80FF0000),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF00FF00), width: 2),
          ),
          child: const Center(child: Text('Hello', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
        ),
      ),
    ])));

    final List<ReplayWireframe> wireframes = walk(tester);
    final ReplayWireframe background = wireframes.first;
    expect(background.kind, ReplayWireframeKind.shape);
    expect(background.background, 0x102030FF);
    expect(background.frame, const Rect.fromLTWH(0, 0, 400, 800));

    final ReplayWireframe card = wireframes.firstWhere((ReplayWireframe w) => w.background == 0xFF000080);
    expect(card.frame, const Rect.fromLTWH(20, 40, 200, 100));
    expect(card.cornerRadius, 12);
    expect(card.borderColor, 0x00FF00FF);
    expect(card.borderWidth, 2);

    final ReplayWireframe hello = texts(wireframes).single;
    expect(hello.text!.value, 'Hello');
    expect(hello.text!.fontSize, 20);
    expect(hello.text!.isBold, isTrue);
    expect(hello.role, ReplayTextRole.display);
    expect(card.frame.contains(hello.frame.center), isTrue);
    expect(wireframes.indexOf(card), lessThan(wireframes.indexOf(hello)));
  });

  testWidgets('skips routes an opaque route covers and keeps them after it pops', (WidgetTester tester) async {
    final GlobalKey<NavigatorState> navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Scaffold(body: Text('First'))));
    expect(texts(walk(tester)).map(valueOf), contains('First'));

    navigator.currentState!.push(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => const Scaffold(body: Text('Second')),
    ));
    await tester.pumpAndSettle();
    final Iterable<String?> covered = texts(walk(tester)).map(valueOf);
    expect(covered, contains('Second'));
    expect(covered, isNot(contains('First')));

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    final Iterable<String?> popped = texts(walk(tester)).map(valueOf);
    expect(popped, contains('First'));
    expect(popped, isNot(contains('Second')));
  });

  testWidgets('skips hidden IndexedStack children, Offstage and transparent subtrees', (WidgetTester tester) async {
    await tester.pumpWidget(app(Column(children: <Widget>[
      const SizedBox(height: 40, child: IndexedStack(index: 1, children: <Widget>[Text('Zero'), Text('One')])),
      const Offstage(child: Text('Offstage')),
      const Opacity(opacity: 0, child: Text('Invisible')),
      const Opacity(opacity: 0.5, child: Text('Half')),
    ])));
    final List<ReplayWireframe> wireframes = walk(tester);
    expect(texts(wireframes).map(valueOf), <String>['One', 'Half']);
    expect(texts(wireframes).last.opacity, 0.5);
  });

  testWidgets('clips to scroll views and drops what scrolled out', (WidgetTester tester) async {
    await tester.pumpWidget(app(Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 200,
        height: 100,
        child: ListView(children: List<Widget>.generate(20, (int i) => SizedBox(height: 30, child: Text('Row $i')))),
      ),
    )));
    final List<ReplayWireframe> wireframes = walk(tester);
    final List<ReplayWireframe> rows = texts(wireframes).toList();
    expect(rows.first.text!.value, 'Row 0');
    expect(rows.map(valueOf), isNot(contains('Row 19')));
    final ReplayWireframe partial = rows.firstWhere((ReplayWireframe w) => w.text!.value == 'Row 3');
    expect(partial.clip, isNotNull);
    expect(partial.clip!.bottom, 100);
  });

  testWidgets('scales text and geometry by ancestor transforms', (WidgetTester tester) async {
    await tester.pumpWidget(app(Align(
      alignment: Alignment.topLeft,
      child: Transform.scale(
        scale: 2,
        alignment: Alignment.topLeft,
        child: const Text('Big', style: TextStyle(fontSize: 10)),
      ),
    )));
    final ReplayWireframe big = texts(walk(tester)).single;
    expect(big.text!.fontSize, 20);
    expect(big.frame.left, 0);
    expect(big.frame.height, greaterThanOrEqualTo(20));
  });

  testWidgets('marks text inputs and secure inputs by role', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: <Widget>[
          TextField(controller: TextEditingController(text: 'typed')),
          TextField(controller: TextEditingController(text: 'secret'), obscureText: true),
          TextField(controller: TextEditingController(text: '123456'), autofillHints: const <String>[AutofillHints.oneTimeCode]),
        ]),
      ),
    ));
    final List<ReplayWireframe> inputs = texts(walk(tester)).toList();
    expect(inputs.map((ReplayWireframe w) => w.role),
        <ReplayTextRole>[ReplayTextRole.input, ReplayTextRole.secure, ReplayTextRole.secure]);
    expect(inputs.first.text!.value, 'typed');
  });

  testWidgets('applies privacy overrides to their subtree and hides with one placeholder', (WidgetTester tester) async {
    await tester.pumpWidget(app(const Column(children: <Widget>[
      ReplayPrivacy(mode: ReplayPrivacyOverride.unmask, child: Text('Shown')),
      ReplayPrivacy(mode: ReplayPrivacyOverride.hide, child: SizedBox(width: 100, height: 50, child: Text('Hidden'))),
      Text('Default'),
    ])));
    final List<ReplayWireframe> wireframes = walk(tester);
    expect(texts(wireframes).map(valueOf), <String>['Shown', 'Default']);
    expect(texts(wireframes).first.privacy, ReplayPrivacyOverride.unmask.index);
    expect(texts(wireframes).last.privacy, isNull);
    final ReplayWireframe hidden = wireframes.singleWhere((ReplayWireframe w) => w.kind == ReplayWireframeKind.placeholder);
    expect(hidden.label, 'hidden');
    expect(hidden.privacy, ReplayPrivacyOverride.hide.index);
    expect(hidden.frame.size, const Size(100, 50));
  });

  testWidgets('draws icons and images as image wireframes', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Icon(Icons.star, color: const Color(0xFFFF8800)))));
    final ReplayWireframe icon = walk(tester).singleWhere((ReplayWireframe w) => w.kind == ReplayWireframeKind.image);
    expect(icon.label, 'icon');
    expect(icon.background, 0xFF8800FF);
  });

  testWidgets('keeps keys unique in a walk and stable across walks', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('Title')),
        body: ListView(children: List<Widget>.generate(30, (int i) => ListTile(title: Text('Item $i')))),
      ),
    ));
    final ReplayWalker walker = ReplayWalker();
    final List<ReplayWireframe> first = walk(tester, walker);
    final List<ReplayWireframe> second = walk(tester, walker);
    final List<int> keys = first.map((ReplayWireframe w) => w.key).toList();
    expect(keys.toSet().length, keys.length);
    expect(second.map((ReplayWireframe w) => w.key), keys);
    expect(keys.every((int key) => key >= 0 && key <= 0xFFFFFFFF), isTrue);
  });
}
