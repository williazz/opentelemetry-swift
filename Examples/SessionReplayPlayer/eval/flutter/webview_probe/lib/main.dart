import 'package:flutter/material.dart';
import 'package:otel_eval_telemetry/otel_eval_telemetry.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String probePage = '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  body { font-family: -apple-system, sans-serif; margin: 0; padding: 16px; background: #fdf6e3; color: #222; }
  h1 { font-size: 28px; margin: 0 0 8px; color: #0072B2; }
  p { font-size: 16px; line-height: 1.4; }
  form { display: flex; gap: 8px; margin: 12px 0; }
  input { flex: 1; font-size: 16px; padding: 8px; border: 1px solid #999; border-radius: 6px; }
  button { font-size: 16px; padding: 8px 14px; border: 0; border-radius: 6px; background: #E69F00; color: #000; }
  ol { padding-left: 28px; }
  li { font-size: 18px; padding: 10px 0; border-bottom: 1px solid #ddd; }
</style>
</head>
<body>
<h1>Web view probe</h1>
<p>This page runs inside webview_flutter's WKWebView. Session replay records it with rrweb.</p>
<form id="add" onsubmit="event.preventDefault(); append(document.getElementById('item').value);">
  <input id="item" type="text" placeholder="New item">
  <button id="append" type="submit">Append</button>
</form>
<ol id="list"></ol>
<script>
  const list = document.getElementById('list');
  function append(text) {
    const li = document.createElement('li');
    li.textContent = text || ('Item ' + (list.children.length + 1));
    list.appendChild(li);
    document.getElementById('item').value = '';
  }
  for (let i = 1; i <= 20; i++) append('List item ' + i);
</script>
</body>
</html>
''';

void main() {
  runApp(const ProbeApp());
  ReplayEval.start();
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Web view probe',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0072B2)),
      home: const ProbePage(),
    );
  }
}

class ProbePage extends StatefulWidget {
  const ProbePage({super.key});

  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<ProbePage> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..loadHtmlString(probePage);
  int _taps = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter web view probe'),
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      ),
      body: WebViewWidget(controller: _controller),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          setState(() => _taps++);
          _controller.runJavaScript("append('Added by Flutter $_taps')");
        },
        icon: const Icon(Icons.add),
        label: Text('Flutter FAB $_taps'),
      ),
    );
  }
}
