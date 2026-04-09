import re

with open('lib/day_book_pdf_page.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Change StatelessWidget to StatefulWidget
text = text.replace('class DayBookPdfPage extends StatelessWidget {', '''class DayBookPdfPage extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final double totalIn;
  final double totalOut;
  final DateTime? startDate;
  final DateTime? endDate;

  const DayBookPdfPage({
    super.key,
    required this.transactions,
    required this.totalIn,
    required this.totalOut,
    this.startDate,
    this.endDate,
  });

  @override
  State<DayBookPdfPage> createState() => _DayBookPdfPageState();
}

class _DayBookPdfPageState extends State<DayBookPdfPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4.landscape;''', 1)

# Remove the old class body start (as it's replaced above)
text = re.sub(r'  final List<Map<String, dynamic>> transactions;.*?  }\n', '', text, count=1, flags=re.DOTALL)

# 2. Add 'widget.' to 'totalIn', 'totalOut', 'transactions', 'startDate', 'endDate'
text = re.sub(r'(?<!\.)\b(transactions|totalIn|totalOut|startDate|endDate)\b', r'widget.\1', text)

# 3. Fix the PdfPreview configuration
text = text.replace('''          allowPrinting: false, // Use custom action
          allowSharing: false, // Use custom action
          canChangeOrientation: false,
          canChangePageFormat: false,''', '''          allowPrinting: false, // Use custom action
          allowSharing: false, // Use custom action
          canChangeOrientation: false,
          initialPageFormat: PdfPageFormat.a4.landscape,
          onPageFormatChanged: (format) {
            setState(() {
              _currentFormat = format;
            });
          },
          pageFormats: const {
            'A4': PdfPageFormat.a4,
            'A5': PdfPageFormat.a5,
          },''', 1)

# 4. Fix _sharePdf and _printPdf to use _currentFormat
text = text.replace('''  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape);''', '''  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat);''', 1)

text = text.replace('''  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(PdfPageFormat.a4.landscape);''', '''  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _buildPdf(_currentFormat);''', 1)

with open('lib/day_book_pdf_page.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print("Done")
