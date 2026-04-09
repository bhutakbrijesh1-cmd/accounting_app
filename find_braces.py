lines = []
with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    lines = f.readlines()

brace_count = 0
class_started = False

for i, line in enumerate(lines):
    if 'class CloudSyncService' in line:
        class_started = True
        brace_count += line.count('{')
        brace_count -= line.count('}')
        continue
    
    if class_started:
        # Avoid counting braces inside strings
        # A simple hack: just count the literal braces
        # But wait, there might be strings, let's ignore them for now
        brace_count += line.count('{')
        brace_count -= line.count('}')
        if brace_count <= 0:
            print(f'Class closed at line {i + 1}! Line content: {line.strip()}')
            break
            
