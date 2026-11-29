// Workroom — connection settings.
// Fill these from Supabase Dashboard → Project Settings → API.
// The anon key is safe to ship in the browser: every table is protected by
// Row Level Security. Never put the service_role key here.
// Leave them empty to open Workroom in demo mode (sample data, nothing saved).
window.WORKROOM_CONFIG = {
  supabaseUrl: "https://supabase.com/dashboard/project/bcpexaexhiwtwaqfhqsb",      // e.g. "https://abcdefghijkl.supabase.co"
  supabaseAnonKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJjcGV4YWV4aGl3dHdhcWZocXNiIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU5NTA5NzIsImV4cCI6MjExMTUyNjk3Mn0.xXFp_h153ZBdM1wq_w7EpljHZH7rArQ6RO1umQwfnSc",  // the "anon public" key
  siteUrl: "https://www.consilia.agency/"           // optional: the address people open Workroom at (used in invite / reset links)
};
