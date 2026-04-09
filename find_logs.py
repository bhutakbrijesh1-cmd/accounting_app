import os
import glob

brain_dir = r"C:\Users\Admin\.gemini\antigravity\brain"
for file in glob.glob(brain_dir + r"\*\.system_generated\logs\overview.txt"):
    print(f"Scanning {file}...")
    with open(file, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()
        
        # count occurrences of view_file of cloud_sync_service.dart
        import re
        matches = re.finditer(r'view_file', content)
        count = sum(1 for match in re.finditer(r'cloud_sync_service\.dart', content))
        if count > 0:
            print(f"--> Found {count} occurrences of cloud_sync_service.dart in {file}")
