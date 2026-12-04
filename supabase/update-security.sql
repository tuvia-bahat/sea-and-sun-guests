-- חיזוק אבטחה: הגנה מפני הצפה ברישומים. הדביקו את כל הקובץ ב-SQL Editor והריצו. אין צורך לערוך שום דבר.
-- נוגע רק באובייקטים של seasun_ ולא מוחק נתונים.

create index if not exists seasun_visitors_created_idx on public.seasun_visitors (created_at);

create or replace function public.seasun_limit_spam()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- השרת קובע את זמן הרישום והסטטוס, ולא מי ששלח
  new.created_at := now();
  new.status := 'pending';
  new.handled_at := null;

  -- רישומים נבדקים אחד אחרי השני, כדי שבקשות במקביל לא יעקפו את המגבלה
  perform pg_advisory_xact_lock(hashtext('seasun_limit_spam'));

  -- עד 5 רישומים לאותו טלפון או לאותו רכב ב-10 דקות
  if (select count(*) from public.seasun_visitors
      where phone = new.phone and created_at > now() - interval '10 minutes') >= 5
     or (select count(*) from public.seasun_visitors
         where plate = new.plate and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'too_many';
  end if;

  -- תקרה כללית: עד 60 רישומים בכל 10 דקות מכל המקורות יחד
  if (select count(*) from public.seasun_visitors
      where created_at > now() - interval '10 minutes') >= 60 then
    raise exception 'too_many';
  end if;

  return new;
end $$;

-- פונקציית בדיקת הסיסמה היא פנימית בלבד, ולא אמורה להיות זמינה ישירות מהאתר
revoke all on function public.seasun_check(text) from public, anon, authenticated;
