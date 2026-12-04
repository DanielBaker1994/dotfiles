// clip.js — put an .html file on the macOS clipboard as rich text (HTML + plain), like a copy from Chrome.
//   osascript -l JavaScript clip.js OUT.email.html [PLAIN.txt]
ObjC.import('AppKit');
function run(argv) {
  const html = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null);
  let plain;
  if (argv.length > 1 && argv[1]) {
    plain = $.NSString.stringWithContentsOfFileEncodingError(argv[1], $.NSUTF8StringEncoding, null);
  } else {
    const data = html.dataUsingEncoding($.NSUTF8StringEncoding);
    plain = $.NSAttributedString.alloc.initWithHTMLDocumentAttributes(data, null).string;
  }
  const pb = $.NSPasteboard.generalPasteboard;
  pb.clearContents;
  pb.setStringForType(html, $.NSPasteboardTypeHTML);
  pb.setStringForType(plain, $.NSPasteboardTypeString);
}
