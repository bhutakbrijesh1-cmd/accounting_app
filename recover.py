import json
import re

files = [
    r"C:\Users\Admin\.gemini\antigravity\brain\ab7e37f7-c709-4520-8721-a16fa10e6569\.system_generated\logs\overview.txt",
    r"C:\Users\Admin\.gemini\antigravity\brain\4ecb7874-4ef7-4415-86c3-884262802ff5\.system_generated\logs\overview.txt",
    r"C:\Users\Admin\.gemini\antigravity\brain\e892139b-b4d9-4880-8ce7-8748f23de80b\.system_generated\logs\overview.txt"
]

for filepath in files:
    try:
        with open(filepath, 'r', encoding='utf-8', errors='ignore') as f:
            content = f.read()
            # Searching for the tool response for view_file
            matches = re.finditer(r'TOOL_RESPONSE: default_api:view_file\n`json\n(.*?)\n`', content, flags=re.DOTALL)
            for match in matches:
                try:
                    js = json.loads(match.group(1))
                    if 'cloud_sync_service.dart' in json.dumps(js):
                        print(f"FOUND one view_file of cloud_sync_service.dart in {filepath}!")
                        # Write the file content to a recovery file!
                        if 'file_contents' in js:
                            with open('recovered_cloud_sync.dart', 'w', encoding='utf-8') as outf:
                                outf.write(js['file_contents'])
                                print("WROTE RECOVERED FILE!!")
                                exit(0)
                        elif 'output' in js:
                            with open('recovered_cloud_sync.dart', 'w', encoding='utf-8') as outf:
                                outf.write(js['output'])
                                print("WROTE RECOVERED FILE!!")
                                exit(0)
                except Exception as e:
                    pass
    except Exception as e:
        print(f"Error opening {filepath}: {e}")

print("Done scanning.")
