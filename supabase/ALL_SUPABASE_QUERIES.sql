-- SHIFTWISE | CRACKER FACTORY HRM
-- Complete Supabase PostgreSQL schema and security setup
-- Run once in Supabase Dashboard > SQL Editor, on a NEW project.
-- Review before applying to an existing database. PostgreSQL statements are idempotent where practical.
-- Never place service_role/secret keys in the frontend.

create extension if not exists pgcrypto;

-- 01. Role-aware identity; never trust a browser-provided role.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null default '',
  role text not null default 'employee' check (role in ('admin','hr','supervisor','employee')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.current_role() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role from public.profiles p where p.id = (select auth.uid())),'employee');
$$;

create or replace function public.is_hr() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select public.current_role()) in ('admin','hr');
$$;

create or replace function public.is_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select (select public.current_role()) in ('admin','hr','supervisor');
$$;

grant execute on function public.current_role() to authenticated;
grant execute on function public.is_hr() to authenticated;
grant execute on function public.is_staff() to authenticated;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id,email,full_name,role)
  values (new.id, coalesce(new.email,''), coalesce(new.raw_user_meta_data->>'full_name',''), 'employee')
  on conflict(id) do update set email=excluded.email;
  return new;
end $$;
drop trigger if exists trg_auth_user_created on auth.users;
create trigger trg_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

create or replace function public.set_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end $$;

-- 02. Organization master data.
create table if not exists public.departments (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  code text not null unique,
  color text not null default '#58ad90',
  created_at timestamptz not null default now()
);

create table if not exists public.shifts (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  starts_at time not null,
  ends_at time not null,
  break_minutes integer not null default 30 check (break_minutes between 0 and 480),
  created_at timestamptz not null default now()
);

create table if not exists public.employees (
  id uuid primary key default gen_random_uuid(),
  employee_code text not null unique,
  auth_user_id uuid unique references auth.users(id) on delete set null,
  full_name text not null,
  email text,
  phone text,
  emergency_contact text,
  department_id uuid references public.departments(id) on delete set null,
  shift_id uuid references public.shifts(id) on delete set null,
  job_title text,
  employment_type text not null default 'Permanent' check (employment_type in ('Permanent','Contract','Temporary','Apprentice')),
  status text not null default 'Active' check (status in ('Active','Inactive','On leave')),
  joined_on date,
  daily_wage numeric(12,2) not null default 0 check (daily_wage>=0),
  avatar text not null default '#cde9d9',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists employees_email_unique on public.employees(lower(email)) where email is not null;
create index if not exists employees_dept_idx on public.employees(department_id);
create index if not exists employees_shift_idx on public.employees(shift_id);

-- HR creates employee before or after the employee has registered.
-- Only link to a CONFIRMED email belonging to a Supabase auth user.
create or replace function public.link_employee_account() returns trigger
language plpgsql security definer set search_path = '' as $$
declare found_id uuid;
begin
  if new.email is not null then
    select u.id into found_id from auth.users u
    where lower(u.email) = lower(new.email) and u.email_confirmed_at is not null
    limit 1;
    if found_id is not null then new.auth_user_id := found_id; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_link_employee_account on public.employees;
create trigger trg_link_employee_account before insert or update of email
on public.employees for each row execute function public.link_employee_account();

create or replace function public.link_employees_after_confirmation() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.email_confirmed_at is not null then
    update public.employees e set auth_user_id = new.id
    where lower(e.email) = lower(new.email) and (e.auth_user_id is null or e.auth_user_id = new.id);
  end if;
  return new;
end $$;
drop trigger if exists trg_auth_user_confirmed on auth.users;
create trigger trg_auth_user_confirmed after update of email_confirmed_at
on auth.users for each row execute function public.link_employees_after_confirmation();

create or replace function public.is_own_employee(p_employee uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.employees e where e.id=p_employee and e.auth_user_id=(select auth.uid()));
$$;
grant execute on function public.is_own_employee(uuid) to authenticated;

-- 03. Attendance & leave operations.
create table if not exists public.attendance (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  work_date date not null,
  status text not null check (status in ('Present','Absent','Late','Half-day','On leave','Holiday')),
  check_in time,
  check_out time,
  overtime_hours numeric(6,2) not null default 0 check(overtime_hours>=0 and overtime_hours<=24),
  remarks text,
  marked_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(employee_id,work_date)
);
create index if not exists attendance_date_idx on public.attendance(work_date);
create index if not exists attendance_employee_date_idx on public.attendance(employee_id,work_date desc);

create table if not exists public.leaves (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  leave_type text not null check (leave_type in ('Casual','Sick','Earned','Unpaid','Maternity','Paternity','Other')),
  start_date date not null,
  end_date date not null,
  days integer not null check(days between 1 and 365),
  reason text not null,
  status text not null default 'Pending' check(status in ('Pending','Approved','Rejected','Cancelled')),
  review_note text,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint end_after_start check(end_date>=start_date)
);
create index if not exists leaves_employee_idx on public.leaves(employee_id,start_date);
create index if not exists leaves_pending_idx on public.leaves(status) where status='Pending';

create table if not exists public.overtime (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  work_date date not null,
  hours numeric(5,2) not null check(hours>0 and hours<=24),
  reason text,
  status text not null default 'Pending' check(status in ('Pending','Approved','Rejected')),
  approved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.holidays (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  holiday_date date not null unique,
  is_paid boolean not null default true
);

-- 04. Wages and communications.
create table if not exists public.payroll (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employees(id) on delete cascade,
  pay_period text not null check(pay_period ~ '^\d{4}-\d{2}$'),
  working_days numeric(6,2) not null default 0,
  paid_days numeric(6,2) not null default 0,
  leave_days numeric(6,2) not null default 0,
  base_pay numeric(12,2) not null default 0,
  overtime_pay numeric(12,2) not null default 0,
  deductions numeric(12,2) not null default 0,
  net_pay numeric(12,2) not null default 0,
  status text not null default 'Draft' check(status in ('Draft','Approved','Paid')),
  generated_by uuid references auth.users(id) on delete set null,
  generated_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(employee_id,pay_period)
);

create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  priority text not null default 'General' check(priority in ('General','Important')),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.settings (
  id text primary key default 'main' check(id='main'),
  company_name text not null default 'GoldenCrust Crackers',
  currency text not null default 'INR',
  attendance_grace_minutes integer not null default 10 check(attendance_grace_minutes between 0 and 120),
  overtime_multiplier numeric(5,2) not null default 1.5 check(overtime_multiplier between 1 and 5),
  default_weekly_off text not null default 'Sunday',
  updated_at timestamptz not null default now()
);
insert into public.settings(id,company_name) values('main','GoldenCrust Crackers') on conflict(id) do nothing;

create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  actor uuid references auth.users(id) on delete set null,
  entity text not null,
  record_id text not null,
  action text not null,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- 05. Update timestamps.
drop trigger if exists trg_profiles_updated on public.profiles;
create trigger trg_profiles_updated before update on public.profiles for each row execute function public.set_updated_at();
drop trigger if exists trg_employees_updated on public.employees;
create trigger trg_employees_updated before update on public.employees for each row execute function public.set_updated_at();
drop trigger if exists trg_attendance_updated on public.attendance;
create trigger trg_attendance_updated before update on public.attendance for each row execute function public.set_updated_at();
drop trigger if exists trg_leaves_updated on public.leaves;
create trigger trg_leaves_updated before update on public.leaves for each row execute function public.set_updated_at();
drop trigger if exists trg_payroll_updated on public.payroll;
create trigger trg_payroll_updated before update on public.payroll for each row execute function public.set_updated_at();
drop trigger if exists trg_settings_updated on public.settings;
create trigger trg_settings_updated before update on public.settings for each row execute function public.set_updated_at();

-- 06. RLS: default-deny public, least privilege for authenticated accounts.
alter table public.profiles enable row level security;
alter table public.departments enable row level security;
alter table public.shifts enable row level security;
alter table public.employees enable row level security;
alter table public.attendance enable row level security;
alter table public.leaves enable row level security;
alter table public.overtime enable row level security;
alter table public.holidays enable row level security;
alter table public.payroll enable row level security;
alter table public.announcements enable row level security;
alter table public.settings enable row level security;
alter table public.audit_log enable row level security;

-- Drop only ShiftWise-owned policies to support reruns.
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated using(id=(select auth.uid()) or (select public.is_staff()));
-- No direct client updates to roles, because users must not self-promote.

drop policy if exists departments_read on public.departments;
create policy departments_read on public.departments for select to authenticated using(true);
drop policy if exists departments_hr_all on public.departments;
create policy departments_hr_all on public.departments for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists shifts_read on public.shifts;
create policy shifts_read on public.shifts for select to authenticated using(true);
drop policy if exists shifts_hr_all on public.shifts;
create policy shifts_hr_all on public.shifts for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists employees_read on public.employees;
create policy employees_read on public.employees for select to authenticated using((select public.is_staff()) or auth_user_id=(select auth.uid()));
drop policy if exists employees_hr_all on public.employees;
create policy employees_hr_all on public.employees for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists attendance_read on public.attendance;
create policy attendance_read on public.attendance for select to authenticated using((select public.is_staff()) or (select public.is_own_employee(employee_id)));
drop policy if exists attendance_staff_write on public.attendance;
create policy attendance_staff_write on public.attendance for all to authenticated using((select public.is_staff())) with check((select public.is_staff()));

drop policy if exists leaves_read on public.leaves;
create policy leaves_read on public.leaves for select to authenticated using((select public.is_staff()) or (select public.is_own_employee(employee_id)));
drop policy if exists leaves_employee_insert on public.leaves;
create policy leaves_employee_insert on public.leaves for insert to authenticated
with check((select public.is_own_employee(employee_id)) and status='Pending' and reviewed_by is null and reviewed_at is null);
drop policy if exists leaves_hr_insert on public.leaves;
create policy leaves_hr_insert on public.leaves for insert to authenticated with check((select public.is_hr()));
-- Leave status updates ONLY via secure RPC below; no direct update policy.

drop policy if exists overtime_read on public.overtime;
create policy overtime_read on public.overtime for select to authenticated using((select public.is_staff()) or (select public.is_own_employee(employee_id)));
drop policy if exists overtime_staff_insert on public.overtime;
create policy overtime_staff_insert on public.overtime for insert to authenticated with check((select public.is_staff()) and status='Pending');
drop policy if exists overtime_hr_update on public.overtime;
create policy overtime_hr_update on public.overtime for update to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists holidays_read on public.holidays;
create policy holidays_read on public.holidays for select to authenticated using(true);
drop policy if exists holidays_hr_all on public.holidays;
create policy holidays_hr_all on public.holidays for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists payroll_read on public.payroll;
create policy payroll_read on public.payroll for select to authenticated using((select public.is_hr()) or (select public.is_own_employee(employee_id)));
-- Direct client payroll writes disallowed. Generate payroll using RPC below.

drop policy if exists announcements_read on public.announcements;
create policy announcements_read on public.announcements for select to authenticated using(true);
drop policy if exists announcements_hr_all on public.announcements;
create policy announcements_hr_all on public.announcements for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select to authenticated using(true);
drop policy if exists settings_hr_all on public.settings;
create policy settings_hr_all on public.settings for all to authenticated using((select public.is_hr())) with check((select public.is_hr()));

drop policy if exists audit_hr_read on public.audit_log;
create policy audit_hr_read on public.audit_log for select to authenticated using((select public.is_hr()));

-- 07. Controlled leave approval with audit trail.
create or replace function public.review_leave(p_leave_id uuid,p_decision text,p_review_note text default '')
returns public.leaves language plpgsql security definer set search_path = '' as $$
declare v_leave public.leaves;
begin
  if not public.is_hr() then raise exception 'Only HR/admin can review leave'; end if;
  if p_decision not in ('Approved','Rejected') then raise exception 'Invalid decision'; end if;
  if p_decision='Rejected' and length(trim(coalesce(p_review_note,'')))=0 then raise exception 'Rejection note required'; end if;
  update public.leaves set status=p_decision,review_note=p_review_note,reviewed_by=auth.uid(),reviewed_at=now()
  where id=p_leave_id and status='Pending' returning * into v_leave;
  if not found then raise exception 'Leave request not found or already reviewed'; end if;
  insert into public.audit_log(actor,entity,record_id,action,detail)
  values(auth.uid(),'leaves',p_leave_id::text,p_decision,jsonb_build_object('note',p_review_note));
  return v_leave;
end $$;
revoke all on function public.review_leave(uuid,text,text) from public, anon;
grant execute on function public.review_leave(uuid,text,text) to authenticated;

-- 08. Atomic payroll generation: drafts only; ignores rejected OT and unpaid leave.
-- Set paid days to count attendance marked Present/Late/Half-day and approved paid leave.
-- This is a starter calculation, NOT statutory compliant payroll.
create or replace function public.generate_payroll(p_period text)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_start date;v_end date;v_mult numeric;v_count int:=0;v_emp record;v_work numeric;v_leave numeric;v_oth numeric;v_gross numeric;v_otpay numeric;
begin
  if not public.is_hr() then raise exception 'Only HR/admin can generate payroll'; end if;
  if p_period !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'Use YYYY-MM'; end if;
  v_start:=(p_period||'-01')::date;
  v_end:=(v_start+interval '1 month')::date;
  select overtime_multiplier into v_mult from public.settings where id='main';
  v_mult:=coalesce(v_mult,1.5);
  for v_emp in select * from public.employees where status='Active' loop
    select coalesce(sum(case when status in('Present','Late') then 1 when status='Half-day' then .5 else 0 end),0)
       into v_work from public.attendance where employee_id=v_emp.id and work_date>=v_start and work_date<v_end;
    -- Paid leave days are clamped to the accounting month.
    select coalesce(sum((least(end_date,v_end-1)-greatest(start_date,v_start)+1)),0)
       into v_leave from public.leaves
       where employee_id=v_emp.id and status='Approved' and leave_type not in('Unpaid')
       and start_date < v_end and end_date >= v_start;
    select coalesce(sum(hours),0) into v_oth from public.overtime
       where employee_id=v_emp.id and status='Approved' and work_date>=v_start and work_date<v_end;
    v_gross:=round((v_work+v_leave)*v_emp.daily_wage,2);
    v_otpay:=round((v_oth*(v_emp.daily_wage/8)*v_mult),2);
    insert into public.payroll(employee_id,pay_period,working_days,paid_days,leave_days,base_pay,overtime_pay,deductions,net_pay,status,generated_by)
    values(v_emp.id,p_period,v_work,v_work+v_leave,v_leave,v_gross,v_otpay,0,v_gross+v_otpay,'Draft',auth.uid())
    on conflict(employee_id,pay_period) do update set
      working_days=excluded.working_days,paid_days=excluded.paid_days,leave_days=excluded.leave_days,
      base_pay=excluded.base_pay,overtime_pay=excluded.overtime_pay,
      net_pay=excluded.net_pay,deductions=excluded.deductions,
      generated_by=excluded.generated_by,generated_at=now()
      where public.payroll.status='Draft';
    v_count:=v_count+1;
  end loop;
  insert into public.audit_log(actor,entity,record_id,action,detail)
    values(auth.uid(),'payroll',p_period,'generate_draft',jsonb_build_object('employee_count',v_count));
  return v_count;
end $$;
revoke all on function public.generate_payroll(text) from public, anon;
grant execute on function public.generate_payroll(text) to authenticated;

-- 09. Recommended seed reference values (safe on rerun).
insert into public.departments(name,code,color) values
('Production','PROD','#f5ab54'),('Packaging','PACK','#8b9eff'),
('Quality Control','QC','#53bfa6'),('Maintenance','MAINT','#c793e8'),
('Warehouse','WH','#8bc2d8'),('Administration','ADMIN','#f2a6ad')
on conflict(code) do nothing;
insert into public.shifts(name,code,starts_at,ends_at,break_minutes) values
('Morning shift','A','06:00','14:00',30),
('Evening shift','B','14:00','22:00',30),
('Night shift','C','22:00','06:00',30),
('General','G','09:00','18:00',60)
on conflict(code) do nothing;

-- 10. FIRST ADMIN BOOTSTRAP (IMPORTANT)
-- A. Sign up via /login in the application with your own email.
-- B. Verify the email from Supabase Auth, if email verification is enabled.
-- C. ONLY in Supabase Dashboard > SQL Editor, run this separately after replacing the email:
-- update public.profiles set role='admin' where lower(email)=lower('you@yourfactory.com');
-- D. Refresh and sign back into the application.
-- To assign HR securely, an existing admin must use the SQL editor or a protected server-side role-management function.
-- update public.profiles set role='hr' where lower(email)=lower('hr@yourfactory.com');
-- Never create a public policy allowing employee roles to be updated.

-- 11. Useful administration / reporting queries (run in SQL Editor).
-- Workforce by department:
-- select d.name,count(e.id) workforce from public.departments d left join public.employees e
-- on e.department_id=d.id and e.status='Active' group by d.name order by workforce desc;
-- Today's attendance:
-- select e.employee_code,e.full_name,a.work_date,a.status,a.check_in,a.check_out
-- from public.employees e left join public.attendance a
-- on a.employee_id=e.id and a.work_date=current_date order by e.employee_code;
-- Pending leave approvals:
-- select e.full_name,l.leave_type,l.start_date,l.end_date,l.days,l.reason
-- from public.leaves l join public.employees e on e.id=l.employee_id
-- where l.status='Pending' order by l.created_at;
-- Payroll month totals:
-- select pay_period,sum(base_pay) base_wages,sum(overtime_pay) overtime,sum(net_pay) net_wages
-- from public.payroll group by pay_period order by pay_period desc;
-- Approved overtime hours by employee:
-- select e.full_name,sum(o.hours) approved_hours from public.overtime o
-- join public.employees e on e.id=o.employee_id where o.status='Approved'
-- group by e.full_name order by approved_hours desc;

-- SECURITY / DEPLOYMENT CHECKLIST:
-- [ ] Set Auth email confirmation; configure trusted Site URL and redirects.
-- [ ] Realtime / audit / backups according to company policy.
-- [ ] Enable MFA for admin/HR accounts via Supabase Auth (frontend MFA flow requires expansion).
-- [ ] Never commit employee real identities, national IDs, or bank details to demo seed data.
-- [ ] Payroll is deliberately draft-only; statutory calculations and payslip distribution not provided.
-- [ ] Configure access controls and retention for personal data to applicable local laws.

-- 12. Validate leave durations server-side (do not trust the user's browser).
create or replace function public.validate_leave_dates() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.end_date < new.start_date then raise exception 'Leave end date must not precede start date'; end if;
  new.days := new.end_date - new.start_date + 1;
  if new.days > 365 then raise exception 'Leave request is too long'; end if;
  return new;
end $$;
drop trigger if exists trg_validate_leave_dates on public.leaves;
create trigger trg_validate_leave_dates before insert or update of start_date,end_date,days on public.leaves
for each row execute function public.validate_leave_dates();

-- Handle accounts created with immediately confirmed emails (confirmation disabled).
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id,email,full_name,role)
  values (new.id, coalesce(new.email,''), coalesce(new.raw_user_meta_data->>'full_name',''), 'employee')
  on conflict(id) do update set email=excluded.email;
  if new.email_confirmed_at is not null then
    update public.employees e set auth_user_id=new.id
    where lower(e.email)=lower(new.email) and e.auth_user_id is null;
  end if;
  return new;
end $$;
