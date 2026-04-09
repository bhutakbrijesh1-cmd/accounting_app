import re

with open('lib/services/cloud_sync_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# We need to replace ALL occurrences of verifyAndHealPartyIntegrity
pattern = r"  static Future<bool> verifyAndHealPartyIntegrity\(String partyServerId\).*?return false;\s*\}\s*\}\s*\}"
text = re.sub(pattern, "}\n", text, flags=re.DOTALL)

with open('lib/services/cloud_sync_service.dart', 'w', encoding='utf-8') as f:
    f.write(text)
print('Replaced globally!')
