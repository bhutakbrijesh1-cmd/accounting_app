import re

with open('lib/party_ledger_pdf_page.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Update generatePdfIsolate to accept format
text = text.replace('''    final String partyName = params['partyName'];
    final bool isPreview = params['isPreview'] ?? false;''', '''    final String partyName = params['partyName'];
    final bool isA5 = params['format'] == 'a5';
    final PdfPageFormat format = isA5 ? PdfPageFormat.a5 : PdfPageFormat.a4;
    final bool isPreview = params['isPreview'] ?? false;''', 1)

text = text.replace('''        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,''', '''        pw.MultiPage(
          pageFormat: format,''', 1)

# 2. Update _buildPdf to pass format correctly
text = text.replace('''      'startDate': widget.startDate?.toIso8601String(),
      'endDate': widget.endDate?.toIso8601String(),
      'isPreview': isPreview,''', '''      'startDate': widget.startDate?.toIso8601String(),
      'endDate': widget.endDate?.toIso8601String(),
      'format': format == PdfPageFormat.a5 ? 'a5' : 'a4',
      'isPreview': isPreview,''', 1)

# 3. Add _currentFormat and update share/print/PdfPreview
text = text.replace('''class _PartyLedgerPdfPageState extends State<PartyLedgerPdfPage> {
  int _previewLimit = 200;''', '''class _PartyLedgerPdfPageState extends State<PartyLedgerPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4;
  int _previewLimit = 200;''', 1)

text = text.replace('''  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape, isPreview: false);''', '''  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat, isPreview: false);''', 1)

text = text.replace('''  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape, isPreview: false);''', '''  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat, isPreview: false);''', 1)

text = text.replace('''              canChangeOrientation: false,
              canChangePageFormat: false,''', '''              canChangeOrientation: false,
              initialPageFormat: PdfPageFormat.a4,
              onPageFormatChanged: (format) {
                setState(() {
                  _currentFormat = format;
                });
              },
              pageFormats: const {
                'A4': PdfPageFormat.a4,
                'A5': PdfPageFormat.a5,
              },''', 1)

with open('lib/party_ledger_pdf_page.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print("Done")
