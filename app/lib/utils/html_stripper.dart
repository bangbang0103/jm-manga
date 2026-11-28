/// Strip HTML tags from [html] and return plain text.
final _htmlTagPattern = RegExp(r'<[^>]*>');

String stripHtmlTags(String html) {
  return html.replaceAll(_htmlTagPattern, '').trim();
}
