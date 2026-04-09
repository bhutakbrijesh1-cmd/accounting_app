import json
import re

filepath = r"C:\Users\Admin\.gemini\antigravity\brain\f2d8dc1f-e479-401f-88da-9aada5866b65\.system_generated\logs\overview.txt"
try:
    with open(filepath, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()
        
        # Searching for view_file
        # Format in overview.txt might be like:
        # Tool call: view_file {...}
        # Output: ...
        
        # Let's just find the last time we viewed cloud_sync_service.dart and extract the next few thousand lines
        # But wait, overview.txt contains literal logs.
        # Let's search for "cloud_sync_service.dart"
        matches = list(re.finditer(r'cloud_sync_service\.dart', content))
        print(f"Found {len(matches)} occurrences in {filepath}")
        
        # We can split the file by 'default_api:view_file' or 'view_file'
        parts = content.split('view_file')
        for i, part in enumerate(parts):
            if 'cloud_sync_service.dart' in part[:1000]: # If this part was viewing it
                print(f"Part {i} viewed cloud_sync_service.dart!")
                # the content of the file might be immediately following.
                # Let's just extract all dart code blocks
                code_blocks = re.findall(r'`dart\n(.*?)\n`', part, flags=re.DOTALL)
                if not code_blocks:
                    # sometimes the output doesn't use markdown code blocks
                    pass
                for block in code_blocks:
                    if 'class CloudSyncService' in block:
                        with open(f'recovered_cloud_sync_{i}.dart', 'w', encoding='utf-8') as outf:
                            outf.write(block)
                            print(f"WROTE RECOVERED FILE {i}!!")

except Exception as e:
    print(f"Error: {e}")

print("Done scanning.")
