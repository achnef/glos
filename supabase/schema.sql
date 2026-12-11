-- Głos accounts: run once in Supabase → SQL Editor → New query → Run.
-- Every table is protected by row-level security: people can only see and change their own rows.

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  plan text not null default 'free',
  created_at timestamptz not null default now()
);

create table if not exists public.settings (
  user_id uuid primary key references auth.users on delete cascade default auth.uid(),
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.dictionary (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users on delete cascade default auth.uid(),
  kind text not null check (kind in ('word', 'replace', 'snippet')),
  source text not null check (char_length(source) between 1 and 200),
  target text not null default '' check (char_length(target) <= 4000),
  updated_at timestamptz not null default now(),
  unique (user_id, kind, source)
);

create table if not exists public.usage (
  user_id uuid not null references auth.users on delete cascade,
  week date not null,
  words integer not null default 0,
  primary key (user_id, week)
);

alter table public.profiles enable row level security;
alter table public.settings enable row level security;
alter table public.dictionary enable row level security;
alter table public.usage enable row level security;

drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles for select using (auth.uid() = id);

drop policy if exists "own settings" on public.settings;
create policy "own settings" on public.settings for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "own dictionary" on public.dictionary;
create policy "own dictionary" on public.dictionary for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "own usage" on public.usage;
create policy "own usage" on public.usage for select using (auth.uid() = user_id);

-- A profile row is created for every new account.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id) values (new.id) on conflict do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Weekly word counter, updated by Głos Cloud (service role) after each dictation.
create or replace function public.add_usage(uid uuid, wk date, n integer) returns integer
language sql security definer set search_path = public as $$
  insert into public.usage (user_id, week, words) values (uid, wk, n)
  on conflict (user_id, week) do update set words = public.usage.words + excluded.words
  returning words;
$$;
revoke all on function public.add_usage(uuid, date, integer) from public, anon, authenticated;
