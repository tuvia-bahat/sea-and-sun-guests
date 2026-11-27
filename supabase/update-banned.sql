-- רכבים אסורים + תגי "אושר בעבר" / "סורב בעבר" / "אורח חדש"
-- לפני ההרצה: החליפו בשורה המסומנת את הטקסט בסיסמת מנהל (לפחות 6 תווים, שונה מסיסמת הקבלה).
-- אחר כך הדביקו את כל הקובץ ב-SQL Editor והריצו פעם אחת.
-- להחלפת סיסמת המנהל בעתיד: מריצים שוב עם סיסמה חדשה.

do $$
declare manager_pw text := 'כאן-סיסמת-המנהל';   -- <<< להחליף רק את מה שבין הגרשיים
begin
  if manager_pw = 'כאן-סיסמת-' || 'המנהל' or char_length(manager_pw) < 6 then
    raise exception 'לא הוחלפה סיסמת המנהל (לפחות 6 תווים)';
  end if;
  if exists (select 1 from public.seasun_settings
             where key = 'reception' and value = extensions.crypt(manager_pw, value)) then
    raise exception 'סיסמת המנהל חייבת להיות שונה מסיסמת הקבלה';
  end if;
  insert into public.seasun_settings (key, value)
    values ('manager', extensions.crypt(manager_pw, extensions.gen_salt('bf')))
    on conflict (key) do update set value = excluded.value;
end $$;

create table if not exists public.seasun_banned (
  plate      text primary key check (plate ~ '^[0-9]{7,8}$'),
  note       text not null default '' check (char_length(note) <= 80),
  created_at timestamptz not null default now()
);
alter table public.seasun_banned enable row level security;  -- בלי policies: אין גישה ישירה

-- בדיקת סיסמת מנהל. בכישלון ממתינים שנייה כדי להאט ניחושים.
create or replace function public.seasun_check_manager(pw text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare ok boolean;
begin
  select exists (select 1 from public.seasun_settings
                 where key = 'manager' and value = crypt(coalesce(pw, ''), value)) into ok;
  if not ok then perform pg_sleep(1); end if;
  return ok;
end $$;

-- כניסת מנהל מהמסך
create or replace function public.seasun_manager_login(mpw text)
returns boolean language sql security definer set search_path = public as
$$ select public.seasun_check_manager(mpw) $$;

-- צפייה ברשימה: מספיקה סיסמת קבלה
create or replace function public.seasun_ban_list(pw text)
returns setof public.seasun_banned language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.seasun_check(pw) then raise exception 'unauthorized'; end if;
  return query select * from public.seasun_banned order by created_at desc;
end $$;

-- הוספה והסרה: רק עם סיסמת מנהל
create or replace function public.seasun_ban_add(mpw text, p text, p_note text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.seasun_check_manager(mpw) then raise exception 'unauthorized'; end if;
  insert into public.seasun_banned (plate, note) values (p, trim(coalesce(p_note, '')))
    on conflict (plate) do update set note = excluded.note;
end $$;

create or replace function public.seasun_ban_remove(mpw text, p text)
returns void language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.seasun_check_manager(mpw) then raise exception 'unauthorized'; end if;
  delete from public.seasun_banned where plate = p;
end $$;

-- כל מה שצריך לתגים, לפי מספר רכב
create or replace function public.seasun_flags(pw text, plates text[])
returns table(plate text, entered_count bigint, last_entered timestamptz,
              rejected_count bigint, last_rejected timestamptz,
              banned boolean, ban_note text)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.seasun_check(pw) then raise exception 'unauthorized'; end if;
  return query
    select req.p,
           count(v.id) filter (where v.status = 'entered'),
           max(v.handled_at) filter (where v.status = 'entered'),
           count(v.id) filter (where v.status = 'rejected'),
           max(v.handled_at) filter (where v.status = 'rejected'),
           bool_or(b.plate is not null),
           max(b.note)
      from (select distinct unnest(plates) as p) req
      left join public.seasun_visitors v on v.plate = req.p
      left join public.seasun_banned b on b.plate = req.p
     group by req.p;
end $$;

revoke all on function public.seasun_check_manager(text) from public, anon, authenticated;
revoke all on function public.seasun_manager_login(text) from public;
revoke all on function public.seasun_ban_list(text) from public;
revoke all on function public.seasun_ban_add(text, text, text) from public;
revoke all on function public.seasun_ban_remove(text, text) from public;
revoke all on function public.seasun_flags(text, text[]) from public;
grant execute on function public.seasun_manager_login(text), public.seasun_ban_list(text),
                          public.seasun_ban_add(text, text, text), public.seasun_ban_remove(text, text),
                          public.seasun_flags(text, text[]) to anon, authenticated;

-- הפונקציה הקודמת של התגים כבר לא בשימוש
drop function if exists public.seasun_known(text, text[]);
