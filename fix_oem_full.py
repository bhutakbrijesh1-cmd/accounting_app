import sys

file_path = r'c:\Users\Admin\StudioProjects\digital_accounts\lib\party_details_page.dart'
# We'll replace the entire function to ensure consistency.

new_function = """  List<Widget> _buildOemViewInUi(List<Map<String, dynamic>> transactions) {
     final sortedTxs = List<Map<String, dynamic>>.from(transactions);
     sortedTxs.sort((a, b) => (a['date'] ?? '').compareTo(b['date'] ?? '')); // Oldest First
     final rows = _generateRowsFromList(sortedTxs, 0);

     Widget buildOemCell(List<OemPart> parts, String Function(int, OemPart) textExtractor, {bool isBold = false, bool isRedIfNegative = false, double fontSize = 10}) {
       return Column(
         mainAxisAlignment: MainAxisAlignment.center,
         crossAxisAlignment: CrossAxisAlignment.stretch,
         children: parts.asMap().entries.map((entry) {
           final isLast = entry.key == parts.length - 1;
           final text = textExtractor(entry.key, entry.value);
           final isNegative = text.startsWith('-');
           return Container(
             height: 32, // Fixed height to align borders across columns
             padding: const EdgeInsets.symmetric(horizontal: 1),
             alignment: Alignment.center,
             decoration: BoxDecoration(
               border: isLast ? null : const Border(bottom: BorderSide(color: Colors.black, width: 0.5)),
             ),
             child: Text(text, style: TextStyle(fontSize: fontSize, fontWeight: isBold ? FontWeight.bold : FontWeight.normal, color: (isRedIfNegative && isNegative) ? Colors.red : Colors.black), textAlign: TextAlign.center),
           );
         }).toList(),
       );
     }

     double gTotal = 0;
     for (var row in rows) {
       for (var part in row.parts) {
         if (part.total.isNotEmpty) {
           gTotal += double.tryParse(part.total) ?? 0;
         }
       }
     }

     const tableColumnWidths = {
       0: FlexColumnWidth(1.5), // DATE
       1: FlexColumnWidth(2.2), // DETAILS
       2: FlexColumnWidth(1.1), // CTNS
       3: FlexColumnWidth(1.6), // AMOUNT
       4: FlexColumnWidth(1.2), // RATE
       5: FlexColumnWidth(1.2), // T.RATE
       6: FlexColumnWidth(1.7), // TOTAL
     };

     return [
       SliverPersistentHeader(
         pinned: true,
         delegate: StickyTableHeaderDelegate(
           minHeaderHeight: 28.0,
           maxHeaderHeight: 28.0,
           child: Container(
             color: Colors.white,
             padding: const EdgeInsets.symmetric(horizontal: 8.0),
             alignment: Alignment.bottomCenter,
             child: Table(
               border: TableBorder.all(color: Colors.black, width: 0.5),
               defaultVerticalAlignment: TableCellVerticalAlignment.middle,
               columnWidths: tableColumnWidths,
               children: [
                 TableRow(
                   decoration: const BoxDecoration(color: Color(0xFFF5F5F5)),
                   children: [
                     'DATE', 'DETAILS', 'CTNS', 'AMOUNT', 'RATE', 'T.RATE', 'TOTAL'
                   ].map((t) => Padding(
                     padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                     child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 9, color: Colors.black), textAlign: TextAlign.center),
                   )).toList(),
                 ),
               ],
             ),
           ),
         ),
       ),
       SliverList(
         delegate: SliverChildBuilderDelegate(
           (context, index) {
             final row = rows[index];
             final List<OemPart> nonGstParts = row.parts.where((p) => !p.isGst).toList();
             final List<OemPart> gstParts = row.parts.where((p) => p.isGst).toList();
             final List<TableRow> tableRows = [];

             if (nonGstParts.isNotEmpty) {
               tableRows.add(TableRow(
                 children: [
                    Padding(padding: const EdgeInsets.all(2), child: Text(row.date, style: const TextStyle(fontSize: 8, color: Colors.black), textAlign: TextAlign.center)),
                    Padding(padding: const EdgeInsets.all(2), child: Text(row.details, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black), textAlign: TextAlign.center)),
                    buildOemCell(nonGstParts, (i, p) => i == 0 ? row.ctns : '"'),
                    buildOemCell(nonGstParts, (i, p) {
                      final val = p.amount.isNotEmpty ? p.amount : '';
                      final unt = p.unit.isNotEmpty ? '\\n${p.unit}' : '';
                      return val.isNotEmpty ? '$val$unt' : '';
                    }),
                    buildOemCell(nonGstParts, (i, p) => p.rate),
                    buildOemCell(nonGstParts, (i, p) => p.tRate),
                    buildOemCell(nonGstParts, (i, p) => p.total, isBold: true, isRedIfNegative: true),
                 ],
               ));
             }

             for (var gstPart in gstParts) {
               tableRows.add(TableRow(
                 children: [
                    const Padding(padding: EdgeInsets.all(2), child: Text('"', style: TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center)),
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: Text(gstPart.details, style: const TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center),
                    ),
                    const Padding(padding: EdgeInsets.all(2), child: Text('"', style: TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center)),
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: Text(gstPart.amount.isNotEmpty ? '${gstPart.amount}${gstPart.unit.isNotEmpty ? '\\n${gstPart.unit}' : ''}' : '', style: const TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: Text(gstPart.rate, style: const TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: Text(gstPart.tRate, style: const TextStyle(fontSize: 10, color: Colors.black), textAlign: TextAlign.center),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(2),
                      child: Text(gstPart.total, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: gstPart.total.startsWith('-') ? Colors.red : Colors.black), textAlign: TextAlign.center),
                    ),
                 ],
               ));
             }

             return Container(
               color: Colors.white,
               padding: const EdgeInsets.symmetric(horizontal: 8.0),
               child: Table(
                 border: const TableBorder(
                   left: BorderSide(color: Colors.black, width: 0.5),
                   right: BorderSide(color: Colors.black, width: 0.5),
                   bottom: BorderSide(color: Colors.black, width: 0.5),
                   verticalInside: BorderSide(color: Colors.black, width: 0.5),
                   horizontalInside: BorderSide(color: Colors.black, width: 0.5),
                 ),
                 defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                 columnWidths: tableColumnWidths,
                 children: tableRows,
               )
             );
           },
           childCount: rows.length,
         ),
       ),
"""

with open(file_path, 'r', encoding='utf-8') as f:
    content = f.read()

import re
# Find the range of _buildOemViewInUi function
pattern = re.compile(r'  List<Widget> _buildOemViewInUi\(List<Map<String, dynamic>> transactions\) \{.*?       \),', re.DOTALL)
match = pattern.search(content)

if match:
    start, end = match.start(), match.end()
    # We need to make sure we catch the closing part of the function carefully.
    # The function actually ends later.
    # Let's find the true end (the SliverPadding after the list).
    end_pattern = re.compile(r'        \),\n        SliverPadding\(', re.DOTALL)
    match_end = end_pattern.search(content, start)
    if match_end:
        end = match_end.start() + 10 # capture the closing part or just before SliverPadding
        new_content = content[:start] + new_function + content[end:]
        with open(file_path, 'w', encoding='utf-8') as f:
            f.write(new_content)
        print("Successfully updated the entire function.")
    else:
        print("Could not find appropriate end of function.")
        sys.exit(1)
else:
    print("Could not find start of function.")
    sys.exit(1)
