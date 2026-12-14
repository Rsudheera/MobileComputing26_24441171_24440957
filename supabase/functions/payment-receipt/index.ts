// Forward the caller JWT, not a privileged credential.
import { createHandler } from "./handler.mjs";
Deno.serve(createHandler({
  baseUrl: Deno.env.get("SUPABASE_URL"),
  apiKey: Deno.env.get("SUPABASE_ANON_KEY"),
}));
