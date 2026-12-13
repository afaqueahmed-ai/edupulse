# EduPulse / AcademyFlow

Multi-academy coaching center management: strict RBAC, fee tracking, one-click WhatsApp reminders and a read-only student/parent portal. The whole app is one file, `index.html`, with no build step.

## Run locally

Open `index.html` in a browser. Everything works offline except the Inter font.

Demo staff logins (click **Staff / Academy Login**):

| Academy | Password | Sample rolls |
|---|---|---|
| Bright Future Academy | `admin123` | Class 9 · 001, Class 9 · 002, Class 10 · 001 |
| Al-Noor Coaching Center | `noor123` | Class 8 · 001, Class 7 · 001, Nursery · 001 |

You can also register a new academy from the login dialog. Classes are Nursery, KG, KG1 and Class 1 to Class 10. Roll numbers run from 001 to 060 inside each class, so the portal asks for academy, class and roll number. Each academy has its own isolated students, fees, results and assignments. **Settings → Reset Demo Data** restores the samples.

## Deploy for free

Because it is a static site, any of these work in about two minutes.

**Netlify (easiest):** go to app.netlify.com/drop and drag the folder containing `index.html` onto the page. You get a live `https://….netlify.app` link.

**Vercel:** push the folder to a GitHub repo, then *Add New → Project* on vercel.com, import the repo, leave the framework preset as "Other" and click Deploy. No build command, output directory `.`.

**Render:** *New → Static Site*, connect the repo, build command empty, publish directory `.`.

**GitHub Pages:** push to a repo, then *Settings → Pages → Deploy from branch → main / root*.

## Important: what the demo does and does not protect

The demo stores data in each visitor's own browser (`localStorage`) and checks the admin password in the browser. That is fine for showing the product, but it is **not real security**: anyone with developer tools can read the data on their own device, and data is not shared between devices. Before you take money from real academies, move to Supabase below, where the database itself enforces who can see what.

## Connect Supabase with Row Level Security

All UI code talks only to the `DataService` object in `index.html`. Its functions are already `async`, so moving to Supabase means re-implementing them, not touching the UI.

1. Create a free project at supabase.com.
2. Open **SQL Editor**, paste all of `supabase-schema.sql` and run it. This creates the tables, RLS policies and two functions:
   - `get_student_portal(code, class, roll)` is the only thing anonymous visitors can call. It returns the student profile, results and the assignments for the student's own class and section, and never returns the parent's phone number or fee amount.
   - `create_academy(name, code, city)` lets a signed-in user create an academy and become its admin.
3. **Authentication → Providers**: keep Email enabled. Each academy owner signs up with email and password. This replaces the demo password check. (For quick testing, turn off "Confirm email".)
4. Add the client to `index.html` before the main script and put your keys in (Project Settings → API; the anon key is safe to expose because RLS protects the data):

```html
<script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>
<script>
  const sb = supabase.createClient('https://YOUR-PROJECT.supabase.co', 'YOUR-ANON-KEY');
</script>
```

5. Replace the `DataService` methods. The mapping is direct:

| DataService | Supabase |
|---|---|
| `listAcademiesPublic()` | `sb.from('academies').select('id,name,code,city')` |
| `lookupStudent(academyId, className, roll)` | `sb.rpc('get_student_portal', {p_academy_code: code, p_class_name: className, p_roll_no: roll})` |
| `login(email, password)` | `sb.auth.signInWithPassword({email, password})` |
| `registerAcademy(...)` | `sb.auth.signUp(...)` then `sb.rpc('create_academy', {...})` |
| `listStudents(id)` | `sb.from('students').select('*').eq('academy_id', id)` |
| `addStudent` / `updateStudent` / `toggleFee` | `.insert()` / `.update()` on `students` |
| `deleteStudent` | `.delete()` on `students` (results cascade) |
| `addResult` / `deleteResult` | `.insert()` / `.delete()` on `results` |
| `addAssignment` / `deleteAssignment` | `.insert()` / `.delete()` on `assignments` |

   Column names are snake_case in the database (`roll_no`, `full_name`, `monthly_fee`, …), so map them in your service functions. Keep `assertAdmin` as a UI convenience, but note that the real guard is now RLS: even if someone bypasses the UI, the database rejects writes from anyone who is not in `academy_staff` for that academy.
6. Test the isolation: create two academies with two different users, then confirm user A cannot read or change academy B's rows.

## Selling it to academies

- Give each academy its **code** (shown in Settings) to print on fee slips; parents then use the public portal with a roll number.
- WhatsApp reminders use `wa.me` links, so there is no API cost. The staff member taps the button and sends the message from their own WhatsApp.
- Typical next steps: a subscription gate (Stripe, or manual JazzCash/Easypaisa activation with an `active_until` column on `academies`), a custom domain, and automatic month rollover.
