import 'package:supabase_flutter/supabase_flutter.dart';

void main() async {
  // syntax test
  try {
     final SupabaseClient client = Supabase.instance.client;
     final count = await client.from('transactions').count(CountOption.exact);
  } catch (e) {}
}
