// Workroom — connection settings.
// Fill these from Supabase Dashboard → Project Settings → API.
// The anon key is safe to ship in the browser: every table is protected by
// Row Level Security. Never put the service_role key here.
// Leave them empty to open Workroom in demo mode (sample data, nothing saved).
window.WORKROOM_CONFIG = {
  supabaseUrl: "",      // e.g. "https://abcdefghijkl.supabase.co"
  supabaseAnonKey: "",  // the "anon public" key
  siteUrl: ""           // optional: the address people open Workroom at (used in invite / reset links)
};
