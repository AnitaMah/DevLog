import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:syncfusion_flutter_pdf/pdf.dart';

/// Tags whose content should start a new line in the extracted text, so an
/// HTML chat export reads as separated paragraphs/messages rather than one
/// run-on sentence.
const _blockTags = {
  'p', 'div', 'li', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6',
  'br', 'tr', 'section', 'article',
};

/// Tags whose content is dropped entirely rather than walked - their text
/// isn't readable chat content.
///
/// Beyond `script`/`style`/`noscript`, this also covers standard page
/// furniture (`nav`/`header`/`aside`/`button`) and icon glyphs (`mat-icon`),
/// plus - verified by walking the parsed tree of a real saved Gemini
/// export, not assumed from tag names - its side-nav drawer
/// (`bard-sidenav`, which lists the titles of *other*, unrelated
/// conversations - a privacy leak if left in) and dropdown menus
/// (`mat-menu`). Deliberately `bard-sidenav` and not the broader
/// `side-navigation-v2`/`bard-sidenav-container` wrapping it: those also
/// contain the actual chat content as a *sibling* of the drawer
/// (`bard-sidenav-content`), so skipping them would drop the conversation
/// itself.
///
/// Other providers' exports won't have these tags, so the entries are
/// harmless no-ops there. [_isNoiseElement] below adds broader,
/// class/attribute-based coverage of the same kind of chrome that isn't
/// tied to one provider's current tag names.
const _skippedTags = {
  'script', 'style', 'noscript',
  'nav', 'header', 'aside', 'button', 'mat-icon',
  'bard-sidenav', 'chat-notifications', 'message-actions', 'mat-menu',
};

/// Catches export UI chrome that [_skippedTags] can't reach by tag name
/// alone, identified from a real saved Gemini export:
/// - `hide-on-print`: the class Gemini itself puts on elements it means to
///   exclude from printing/exporting (action buttons, the side nav, the
///   "Gemini can make mistakes" disclaimer) - confirmed, by walking the
///   parsed tree, to never wrap the actual message content, so it's a safe
///   and more update-resistant signal than any specific tag name.
/// - a class starting with `gb_`: Google's cross-product top account bar,
///   which otherwise leaks the signed-in user's name/email into the note.
/// - hidden accessibility text: `role="tooltip"` elements, their
///   `id="cdk-describedby-message-*"` targets, and Angular Material's
///   `cdk-visually-hidden` labels - which duplicate every button's tooltip
///   as plain text, detached from the message it belongs to.
///
/// None of this is conversation content. Other providers' exports are very
/// unlikely to coincidentally use these same classes/ids, so this stays a
/// no-op for them.
bool _isNoiseElement(dom.Element element) {
  if (element.classes.contains('hide-on-print')) return true;
  if (element.classes.any((c) => c.startsWith('gb_'))) return true;
  if (element.attributes['role'] == 'tooltip') return true;
  if (element.id.startsWith('cdk-describedby-message')) return true;
  if (element.classes.contains('cdk-visually-hidden')) return true;
  return false;
}

/// Safety cap on how many DOM nodes the walk below will visit. A corrupted
/// or adversarial export can nest tens of thousands of elements; past this
/// many nodes we stop descending further and return whatever text was
/// gathered so far rather than let extraction run unbounded.
const _maxHtmlNodesWalked = 200000;

/// Extracts readable plain text from an HTML chat export: strips tags,
/// drops `<script>`/`<style>`/`<noscript>` content entirely, and inserts a
/// line break after each block-level element so paragraphs/messages stay
/// visually separated instead of running together.
///
/// Deliberately does not attempt to detect or label individual speaker
/// turns ("You said... / Claude said...") - export markup differs and is
/// unreliable per provider. This produces one flowing, paragraph-separated
/// text dump of the whole conversation, which is enough to make it
/// readable as a note without taking on open-ended per-provider HTML
/// structure maintenance.
String extractTextFromHtml(String rawHtml) {
  final document = html_parser.parse(rawHtml);

  final buffer = StringBuffer();
  _walkHtml(document.body ?? document.documentElement!, buffer);

  return buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// Walks the DOM tree iteratively (an explicit stack instead of recursive
/// calls, and without using [dom.Element.querySelectorAll] - which recurses
/// per depth level internally in the `html` package and so is itself a
/// stack-overflow risk on a deeply nested document) so a pathologically
/// deep/nested document can't blow the call stack - a real risk for a
/// corrupted or adversarial export, where recursive descent would throw an
/// unrecoverable [StackOverflowError]. Also caps total nodes visited
/// ([_maxHtmlNodesWalked]) so a huge document can't make this run
/// unbounded, and drops the content of [_skippedTags] entirely rather than
/// descending into it.
void _walkHtml(dom.Node root, StringBuffer buffer) {
  final stack = [_HtmlFrame(root)];
  var visited = 0;

  while (stack.isNotEmpty) {
    final frame = stack.last;
    final node = frame.node;

    if (node is dom.Text) {
      buffer.write(node.text);
      stack.removeLast();
      continue;
    }
    if (node is! dom.Element) {
      stack.removeLast();
      continue;
    }

    if (frame.childIndex == 0 &&
        (++visited > _maxHtmlNodesWalked ||
            _skippedTags.contains(node.localName) ||
            _isNoiseElement(node))) {
      stack.removeLast(); // cap hit, a skipped-tag subtree, or a11y noise
      continue;
    }

    if (frame.childIndex < node.nodes.length) {
      stack.add(_HtmlFrame(node.nodes[frame.childIndex++]));
    } else {
      // Two newlines (a blank line), not one - so sibling block elements
      // read as separated paragraphs rather than merely separate lines.
      // The whitespace-collapse pass above cleans up the runs of 4+
      // newlines this produces for nested block elements (e.g. a <p>
      // inside a <div>).
      if (_blockTags.contains(node.localName)) buffer.write('\n\n');
      stack.removeLast();
    }
  }
}

class _HtmlFrame {
  final dom.Node node;
  int childIndex = 0;
  _HtmlFrame(this.node);
}

/// Safety cap on how many pages of a PDF get text-extracted. A chat export
/// has no business running past this many pages - a file that does is
/// either corrupted or not actually a chat export, and extracting every
/// page of a huge PDF can take a long time and a lot of memory for no
/// benefit here.
const _maxPdfPagesExtracted = 2000;

/// Extracts the text layer from a PDF chat export. Throws a
/// [FormatException] if the PDF has no extractable text (e.g. it's a
/// scanned image with no text layer) - callers should treat that the same
/// as any other unreadable file (skip it), not create a blank note.
String extractTextFromPdf(List<int> bytes) {
  final document = PdfDocument(inputBytes: bytes);
  try {
    final pageCount = document.pages.count;
    final text = pageCount > _maxPdfPagesExtracted
        ? PdfTextExtractor(document)
            .extractText(startPageIndex: 0, endPageIndex: _maxPdfPagesExtracted - 1)
        : PdfTextExtractor(document).extractText();
    if (text.trim().isEmpty) {
      throw const FormatException('No extractable text (likely a scanned-image PDF)');
    }
    return text;
  } finally {
    document.dispose();
  }
}
