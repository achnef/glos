import { json } from "../../lib/common.js";
import { supabase } from "../../lib/auth.js";

// Public settings the website and apps need to sign people in. The anon key is public by design.
export async function GET(): Promise<Response> {
  const sb = supabase();
  return json({ supabaseUrl: sb?.url || null, supabaseAnonKey: sb?.anon || null, accounts: !!sb });
}
