// Unit tests for the pure HTML-to-text extraction used by the AI chat
// import feature (Session 9). No Flutter widget harness needed - these are
// plain Dart functions.

import 'package:flutter_test/flutter_test.dart';
import 'package:dev_log/helpers/chat_text_extraction.dart';

void main() {
  test('extractTextFromHtml strips tags and preserves paragraph breaks', () {
    const html = '<html><body><p>Hello</p><p>World</p></body></html>';

    expect(extractTextFromHtml(html), 'Hello\n\nWorld');
  });

  test('extractTextFromHtml drops script and style content entirely', () {
    const html = '<body><script>ignored()</script><style>.x{color:red}</style><div>Visible</div></body>';

    expect(extractTextFromHtml(html), 'Visible');
  });

  test('extractTextFromHtml collapses runs of whitespace', () {
    const html = '<body><p>Line   one</p>\n\n\n<p>Line two</p></body>';

    expect(extractTextFromHtml(html), 'Line one\n\nLine two');
  });

  test('extractTextFromHtml handles nested block elements without duplicating text', () {
    const html = '<body><div><p>Nested</p></div></body>';

    expect(extractTextFromHtml(html), 'Nested');
  });

  test('extractTextFromHtml survives deep nesting without stack overflow', () {
    final html = StringBuffer('<body>');
    for (var i = 0; i < 8000; i++) {
      html.write('<div>');
    }
    html.write('Deep');
    for (var i = 0; i < 8000; i++) {
      html.write('</div>');
    }
    html.write('</body>');

    expect(() => extractTextFromHtml(html.toString()), returnsNormally);
  });

  test('extractTextFromHtml drops known chat-export UI chrome', () {
    const html = '''
      <body>
        <bard-sidenav>Past chat 1Past chat 2</bard-sidenav>
        <div class="gb_gd"><div class="gb_5">Jane Doe jane@example.com</div></div>
        <div class="hide-on-print">Thumbs up</div>
        <div role="tooltip">Copy</div>
        <div id="cdk-describedby-message-ng-1-1">Copy response</div>
        <div class="cdk-visually-hidden">Good response</div>
        <p>Actual message text</p>
      </body>
    ''';

    expect(extractTextFromHtml(html), 'Actual message text');
  });

  test('extractTextFromHtml keeps content that sits beside - not inside - skipped chrome', () {
    const html = '''
      <body>
        <side-navigation-v2>
          <bard-sidenav>Past chat 1</bard-sidenav>
          <bard-sidenav-content><p>Real reply</p></bard-sidenav-content>
        </side-navigation-v2>
      </body>
    ''';

    expect(extractTextFromHtml(html), 'Real reply');
  });
}
