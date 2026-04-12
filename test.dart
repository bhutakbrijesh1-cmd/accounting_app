import 'package:supabase_flutter/supabase_flutter.dart'; void main() { final a = SupabaseClient('','').channel('tmp'); print(a.hashCode); }
