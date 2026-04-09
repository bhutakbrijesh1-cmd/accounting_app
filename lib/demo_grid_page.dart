import 'package:flutter/material.dart';

class MyGridPage extends StatelessWidget {
  const MyGridPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('मेरा ग्रिड पेज - Color Demo')),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        itemCount: 12, // Showing O365 Theme Palette
        itemBuilder: (context, index) {
          final colors = [
            const Color(0xFFFFFFFF), // Background 1
            const Color(0xFF000000), // Text 1
            const Color(0xFFE7E6E6), // Background 2
            const Color(0xFF44546A), // Text 2
            const Color(0xFF5B9BD5), // Accent 1
            const Color(0xFFED7D31), // Accent 2
            const Color(0xFFA5A5A5), // Accent 3
            const Color(0xFFFFC000), // Accent 4
            const Color(0xFF4472C4), // Accent 5
            const Color(0xFF70AD47), // Accent 6
            const Color(0xFF0563C1), // Hyperlink
            const Color(0xFF954F72), // Followed Hyperlink
          ];

          final names = [
            'BG 1',
            'Text 1',
            'BG 2',
            'Text 2',
            'Accent 1',
            'Accent 2',
            'Accent 3',
            'Accent 4',
            'Accent 5',
            'Accent 6',
            'Link',
            'F-Link',
          ];

          final color = colors[index];
          final bool isDark = color.computeLuminance() < 0.5;

          return Card(
            color: color,
            elevation: 4,
            child: Center(
              child: Text(
                names[index],
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
