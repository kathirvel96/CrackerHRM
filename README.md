# SHIFTWISE — Cracker Factory HRM

A laptop-first, responsive **Human Resource & Labour Management System** for a cracker / biscuit manufacturing factory.

**Stack:** React 18, TypeScript, Vite, Lucide, Recharts, Supabase (Postgres + Auth + Row Level Security).

## What is included

- Premium workforce overview with attendance cards, live leave queue, department distribution and quick actions.
- **Employee master:** add/edit/delete labour records, ID, department, shift, hiring type, job title, wage, joining date, email, contact, status.
- **Attendance:** date selection, present/absent/late/half-day/on-leave marking, time fields, CSV export.
- **Leave workflow:** employee self-service request, HR approval and rejection with reason, review audit trail.
- **Shifts:** morning/evening/night/general shifts, times, breaks and employee assignment.
- **Overtime:** capture hours, reason, approval and visibility.
- **Payroll preparation:** draft wage calculations from recorded attendance, approved paid leave, and approved overtime; CSV export.
- **Departments:** department creation, headcount and assignments.
- **Announcements:** messages to staff.
- **Reporting:** headcount, employment type, department and CSV exports.
- **Employee portal:** own attendance status, own leave requests, factory news.
- **Access:** Supabase email login, separate HR/admin/supervisor/employee permissions, RLS and security-definer review/payroll functions.
- **Interactive demo:** works without Supabase; local sample data saved to browser storage.

## 1. Run locally (Windows / Mac / Linux)

Install Node.js LTS (20.19+ or 22.12+ recommended), unzip this project and open a terminal in `crackerhrm`:

```bash
npm install
npm run dev
```

Open the URL shown by Vite, typically `http://localhost:5173`.

Use **Explore interactive demo** to test all pages with sample labour records. Demo modifications live in your browser and do not sync to a database. Note: demo mode is intentionally not secured and must not be used for real employee data.

## 2. Connect Supabase

1. Create a Supabase project at https://supabase.com.
2. Open Supabase dashboard > **SQL Editor** > **New query**.
3. Paste the full contents of `supabase/ALL_SUPABASE_QUERIES.sql` (also provided as a standalone `.txt` in the download) and click **Run**.
4. In Supabase dashboard > **Project settings > API**, copy the project URL and public anon/publishable key (not the secret/service-role key).
5. Copy `.env.example` to `.env.local` and replace the two values:

```env
VITE_SUPABASE_URL=https://YOUR-PROJECT.supabase.co
VITE_SUPABASE_ANON_KEY=YOUR_PUBLIC_ANON_OR_PUBLISHABLE_KEY
```

6. Restart the development server (`npm run dev`). The login page now uses Supabase Auth.
7. Set Supabase Authentication > URL Configuration > **Site URL** to your local/deployed website URL. Configure production redirect allowlist.
8. Enable email verification for employee account ownership (recommended).

## 3. First admin setup

The first person cannot promote themselves from the browser, by design.

1. Sign up using your own work email in the application's login screen.
2. Confirm your email (if enabled).
3. In **Supabase SQL Editor** run the following after changing the example email:

```sql
update public.profiles
set role = 'admin'
where lower(email) = lower('you@yourfactory.com');
```

4. Sign out / sign back in or refresh. The admin dashboard becomes available.
5. For another HR manager use the SQL Editor with role `'hr'`; for supervisor role use `'supervisor'`.

## 4. Set up labour records and employee logins

1. Admin/HR adds departments and shift schedules.
2. Admin/HR adds an employee with a **unique employee ID** and their real work email.
3. Employee signs up using **that same verified email address**.
4. The Supabase triggers link the auth account to the employee record when the email is confirmed. If signing up before the HR record, HR saving the matching employee email will link it.
5. Employee will then see **only their own attendance and leave records** through RLS. Managers see wider workforce data depending on role.

Employees cannot change their own wage, employment status, attendance or leave approval. HR/admin cannot be assigned through a customer-facing signup form.

## 5. HR daily workflow

- **Start of shift:** attendance tab > choose date > mark P/A/L/½/LV for each worker.
- **Employee leave:** employee portal > Request leave; HR > Leave requests > Approve or Reject (rejection requires a reason).
- **Overtime:** supervisor/HR creates overtime entry; HR approves.
- **Month end:** HR > Payroll > Generate draft payroll > review and export CSV.
- **Reports:** export workforce report for external Excel / payroll software.

## 6. Database entities and relationships

- `auth.users` -> `profiles` (1:1 authentication role)
- `auth.users` -> `employees.auth_user_id` (optional 1:1 matching verified email)
- `departments` -> `employees` (1:N)
- `shifts` -> `employees` (1:N)
- `employees` -> `attendance` (1:N, one per date)
- `employees` -> `leaves` (1:N)
- `employees` -> `overtime` (1:N)
- `employees` -> `payroll` (1:N, one per period)
- `announcements`, `holidays`, `settings`, `audit_log` (supporting entities)

## 7. Important production-readiness limitations

This is an extensible **starter system**, not a certified statutory payroll or time-clock product.

- Actual wages depend on state/country labour law, weekly rest, minimum wages, PF/EPF, ESI, professional tax, paid/unpaid leave rules, night shift rules, holidays, working-day calendars and employee contracts. **Only draft gross wage calculation is provided**; statutory deductions, final payroll approval, bank disbursement and payslips require additional work and testing.
- Leave duration currently uses **calendar days**. Implement a configurable working-day / holiday engine before production use if your leave policy excludes weekly offs and holidays.
- Attendance is HR/supervisor-entered. Biometric device integration, GPS check-in, kiosk and time-clock sync are **not included**.
- Shift assignment is a current shift per employee. Future multi-day rotas and roster swap approval are **not included**.
- Demo charts use illustrative weekly data; production reporting should calculate actual trends from Supabase attendance records.
- Database rules protect users; however real deployment also needs MFA for privileged users, organization backups, monitoring, privacy notices, password/reset flows, audit expansion, and legal/compliance review.
- The supplied admin interface can create staff employee records but **does not send authenticated invitations**; employees register with their own verified addresses.
- The application is single-organization by design. For several separate factories/legal entities, add an `organization_id` to all data and RLS.

## 8. Deploy

```bash
npm run build
```

Host the `dist/` directory on a static host (Vercel / Netlify / Cloudflare Pages). Configure the same public Vite environment variables in the hosting dashboard, and add your deployed URL to the Supabase Authentication allowed URLs.

## 9. Project structure

```text
crackerhrm/
├── src/
│   ├── App.tsx       # Desktop app, employee portal, forms, business UI
│   ├── data.ts       # Synthetic demo records
│   ├── store.ts      # Supabase CRUD and demo storage
│   ├── style.css     # Responsive design / animation system
│   └── main.tsx      # React entry
├── supabase/
│   └── ALL_SUPABASE_QUERIES.sql
├── .env.example
├── index.html
├── package.json
├── tsconfig.json
├── vite.config.ts
└── README.md
```

All names, phone numbers and wages in demo mode are **fictitious sample data**.
