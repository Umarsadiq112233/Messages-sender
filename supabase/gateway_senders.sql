-- ════════════════════════════════════════════════════════════════════════
-- Paigham — sender numbers, gateway device identity and real failure
-- reasons. Run ONCE in Supabase Dashboard → SQL Editor, BEFORE installing
-- the new app build. Safe to re-run; no existing data is deleted.
-- ════════════════════════════════════════════════════════════════════════

-- 1) Sender numbers: at most 3 per account.
create table if not exists public.sender_numbers (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  number      text not null check (number ~ '^03[0-9]{9}$'),
  sim_slot    int  not null default -1,
  carrier     text not null default '',
  device_id   text not null default '',
  device_name text not null default '',
  created_at  timestamptz not null default now()
);
create unique index if not exists sender_numbers_unique on public.sender_numbers (user_id, number);

create or replace function public.limit_sender_numbers() returns trigger
language plpgsql as $$
begin
  -- Serialises inserts of one account, so two phones cannot both add a 3rd.
  perform pg_advisory_xact_lock(hashtext(new.user_id::text));
  if (select count(*) from public.sender_numbers
        where user_id = new.user_id and number <> new.number) >= 3 then
    raise exception 'An account can have at most 3 sender numbers' using errcode = 'check_violation';
  end if;
  return new;
end $$;

drop trigger if exists sender_numbers_limit on public.sender_numbers;
create trigger sender_numbers_limit before insert on public.sender_numbers
  for each row execute function public.limit_sender_numbers();

alter table public.sender_numbers enable row level security;
drop policy if exists "own sender numbers" on public.sender_numbers;
create policy "own sender numbers" on public.sender_numbers
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
revoke all on public.sender_numbers from anon;
grant select, insert, update, delete on public.sender_numbers to authenticated;

-- 2) Which physical phone is the gateway.
alter table public.gateway add column if not exists owner_id text;
alter table public.gateway add column if not exists device_id text;

-- 3) Sender stamp and the phone's raw error code on every message.
alter table public.delivery_logs add column if not exists gateway_device text;
alter table public.delivery_logs add column if not exists sim_slot int;
alter table public.delivery_logs add column if not exists sender_number text;
alter table public.delivery_logs add column if not exists error_code text;

alter table public.delivery_logs drop constraint if exists delivery_logs_reason_check;
alter table public.delivery_logs add constraint delivery_logs_reason_check
  check (reason in ('networkBusy', 'numberOff', 'timeout', 'lowBalance', 'notExist', 'stopped',
                    'noPermission', 'noSim', 'limitReached',
                    'radioOff', 'noService', 'carrierRejected', 'deviceLimit'));

alter table public.delivery_logs drop constraint if exists delivery_logs_status_check;
alter table public.delivery_logs add constraint delivery_logs_status_check
  check (status in ('pending', 'sending', 'sent', 'failed', 'unconfirmed'));

-- 4) Messages are sent immediately (no delay between them).
alter table public.app_settings add column if not exists sim_slot int not null default -1;
alter table public.app_settings drop constraint if exists app_settings_delay_seconds_check;
alter table public.app_settings add constraint app_settings_delay_seconds_check
  check (delay_seconds between 0 and 5);
alter table public.app_settings alter column delay_seconds set default 0;
update public.app_settings set delay_seconds = 0, test_mode = false;
