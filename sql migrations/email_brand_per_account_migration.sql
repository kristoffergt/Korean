-- Emails wear the account's brand, and a notice email opens the notice
-- (11 Dec, his screenshots of a board email: "It doesnt show GSIS (and its
-- icon), because here it should be GSIS right, cuz my account is Yonsei. It
-- doesnt go directly to the post ... Maybe other emails face similar issues").
-- A Yonsei workspace gets Y GSIS (the Y in the cap beside "GSIS", sender
-- "Y GSIS"); every other account Productivity Tracker with the hourglass, as
-- on the site. An account with no workspace yet (the welcome email) takes the
-- brand its sign-in screen showed, which the page writes into the account's
-- metadata at sign-up.

create or replace function public.email_brand(p_uid uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when (select p.workspace_kind from profiles p where p.id = p_uid) = 'yonsei' then 'ygsis'
    when (select p.workspace_kind from profiles p where p.id = p_uid) is null
     and (select u.raw_user_meta_data->>'brand' from auth.users u where u.id = p_uid) = 'ygsis' then 'ygsis'
    else 'pt' end;
$$;
revoke all on function public.email_brand(uuid) from public;

create or replace function public.email_brand_name(p_brand text)
returns text language sql immutable as $$
  select case when p_brand = 'ygsis' then 'Y GSIS' else 'Productivity Tracker' end;
$$;

create or replace function public.email_from(p_brand text)
returns text language sql immutable as $$
  select email_brand_name(p_brand) || ' <noreply@kristoffergt.com>';
$$;

-- The mark and the words in the dark band at the top. Beside the Y the words
-- are just GSIS, as on the site; with pictures blocked the Y's alt text keeps
-- "Y GSIS" readable.
create or replace function public.email_brand_head(p_brand text)
returns text language sql immutable as $$
  select '<img src="https://kristoffergt.com/' || case when p_brand = 'ygsis' then 'img/ygsis-512.png?v=3' else 'icon-192.png' end
      || '" width="28" height="28" alt="' || case when p_brand = 'ygsis' then 'Y' else '' end
      || '" style="vertical-align:middle;border-radius:7px;margin-right:9px;display:inline-block;border:0;" />'
      || '<span style="font-family:Georgia,''Noto Serif KR'',serif;font-size:18px;font-weight:700;color:#F5F5F6;letter-spacing:0.2px;vertical-align:middle;">'
      || case when p_brand = 'ygsis' then 'GSIS' else 'Productivity Tracker' end || '</span>';
$$;

drop function if exists public.email_shell(text, text);
create or replace function public.email_shell(preheader text, body_html text, brand text default 'pt')
returns text language sql immutable as $$
  select
    '<div style="background:#F5F5F6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,''Inter'',Helvetica,Arial,sans-serif;">' ||
      '<div style="max-width:480px;margin:0 auto;background:#ffffff;border:1px solid rgba(30,31,34,0.12);border-radius:12px;overflow:hidden;">' ||
        '<div style="background:#1E1F22;padding:18px 28px;">' || email_brand_head(brand) || '</div>' ||
        '<div style="padding:28px;font-size:15px;line-height:1.65;color:#1E1F22;">' || body_html || '</div>' ||
        '<div style="padding:16px 28px;border-top:1px solid rgba(30,31,34,0.08);">' ||
          '<p style="margin:0;font-size:11.5px;line-height:1.5;color:#6B6D72;">' || preheader || '</p>' ||
        '</div>' ||
      '</div>' ||
    '</div>';
$$;

create or replace function public.email_shell_for(p_uid uuid, preheader text, body_html text)
returns text language sql stable security definer set search_path = public as $$
  select email_shell(preheader, body_html, email_brand(p_uid));
$$;
revoke all on function public.email_shell_for(uuid, text, text) from public;

-- The senders, edited in place: each replacement must match exactly as many
-- times as given, or the whole migration stops.
do $mig$
declare
  d text;
  fn text;
  edits jsonb;
  e jsonb;
  n int;
begin
  for fn, edits in select * from (values
    ('public.send_daily_recap()', jsonb_build_array(
      jsonb_build_array('''from'', ''Calendar Reminders <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(rec.uid))', 1),
      jsonb_build_array('email_shell(', 'email_shell_for(rec.uid, ', 1),
      jsonb_build_array('email_button(''Open Productivity Tracker'', ', 'email_button(''Open '' || email_brand_name(email_brand(rec.uid)), ', 1))),
    ('public.send_weekly_recap()', jsonb_build_array(
      jsonb_build_array('''from'', ''Calendar Reminders <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(rec.uid))', 1),
      jsonb_build_array('email_shell(', 'email_shell_for(rec.uid, ', 1),
      jsonb_build_array('email_button(''Open Productivity Tracker'', ', 'email_button(''Open '' || email_brand_name(email_brand(rec.uid)), ', 1))),
    ('public.send_due_reminders()', jsonb_build_array(
      jsonb_build_array('''from'', ''Calendar Reminders <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(rec.user_id))', 1),
      jsonb_build_array('email_shell(', 'email_shell_for(rec.user_id, ', 1),
      jsonb_build_array('email_button(''Open Productivity Tracker'', ', 'email_button(''Open '' || email_brand_name(email_brand(rec.user_id)), ', 1))),
    ('public.send_todo_reminders()', jsonb_build_array(
      jsonb_build_array('''from'', ''To-do Reminders <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(rec.user_id))', 1),
      jsonb_build_array('email_shell(', 'email_shell_for(rec.user_id, ', 1))),
    ('public.send_welcome_email()', jsonb_build_array(
      jsonb_build_array('''<img src="https://kristoffergt.com/icon-192.png" width="24" height="24" alt="" style="vertical-align:middle;border-radius:6px;margin-right:8px;display:inline-block;" />'' ||', 'email_brand_head(email_brand(new.id)) ||', 1),
      jsonb_build_array('''<span style="font-family:Georgia,''''Noto Serif KR'''',serif;color:#F5F5F6;font-size:18px;font-weight:bold;letter-spacing:0.02em;vertical-align:middle;">Productivity Tracker</span>'' ||', '', 1),
      jsonb_build_array('''from'', ''Productivity Tracker <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(new.id))', 2),
      jsonb_build_array('  perform net.http_post(', '  if email_brand(new.id) = ''ygsis'' then subject := replace(subject, ''Productivity Tracker'', ''Y GSIS''); body_html := replace(body_html, ''Productivity Tracker'', ''Y GSIS''); end if;' || chr(10) || '  perform net.http_post(', 2))),
    ('public.send_account_deletion_email(uuid, timestamp with time zone)', jsonb_build_array(
      jsonb_build_array('''<img src="https://kristoffergt.com/icon-192.png" width="24" height="24" alt="" style="vertical-align:middle;border-radius:6px;margin-right:8px;display:inline-block;" />'' ||', 'email_brand_head(email_brand(target_user_id)) ||', 1),
      jsonb_build_array('''<span style="font-family:Georgia,''''Noto Serif KR'''',serif;color:#F5F5F6;font-size:18px;font-weight:bold;letter-spacing:0.02em;vertical-align:middle;">Productivity Tracker</span>'' ||', '', 1),
      jsonb_build_array('''from'', ''Productivity Tracker <noreply@kristoffergt.com>''', '''from'', email_from(email_brand(target_user_id))', 1),
      jsonb_build_array('  perform net.http_post(', '  if email_brand(target_user_id) = ''ygsis'' then subject := replace(subject, ''Productivity Tracker'', ''Y GSIS''); body_html := replace(body_html, ''Productivity Tracker'', ''Y GSIS''); end if;' || chr(10) || '  perform net.http_post(', 1)))
  ) as t(fname, fedits)
  loop
    d := pg_get_functiondef(fn::regprocedure);
    for e in select * from jsonb_array_elements(edits) loop
      n := (length(d) - length(replace(d, e->>0, ''))) / greatest(length(e->>0), 1);
      if n <> (e->>2)::int then
        raise exception '% : expected % of %, found %', fn, e->>2, left(e->>0, 60), n;
      end if;
      d := replace(d, e->>0, e->>1);
    end loop;
    execute d;
  end loop;
end
$mig$;

-- The notice email: the account's brand, each notice opening in the site's
-- reader (?go=notice&no=...), and the button opening the one notice, or the
-- board when there are several. The bell's entry carries the notice's number
-- when there is one, and opens it the same way.
create or replace function public.notify_yonsei_board_new_items(items jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  api_key text;
  item jsonb;
  v_article_no text;
  new_items jsonb := '[]'::jsonb;
  rec record;
  my_items jsonb;
  list_html text;
  brand text;
  one_no text;
begin
  for item in select * from jsonb_array_elements(items)
  loop
    v_article_no := substring(item->>'link' from 'articleNo=(\d+)');
    if v_article_no is null then
      continue;
    end if;
    insert into yonsei_board_seen (article_no) values (v_article_no) on conflict (article_no) do nothing;
    if found then
      new_items := new_items || jsonb_build_array(item || jsonb_build_object('no', v_article_no));
    end if;
  end loop;

  if jsonb_array_length(new_items) = 0 then
    return;
  end if;

  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'resend_api_key';
  if api_key is null then
    raise notice 'No Resend API key found in vault';
    return;
  end if;

  for rec in
    select p.id as recipient_id, u.email as user_email, p.display_name, p.notify_yonsei_categories, p.yonsei_hidden_subtags
    from profiles p
    join auth.users u on u.id = p.id
    where p.notify_yonsei_board = true
      and tab_shown_for(p.id, 'yonsei.boards')
  loop
    select jsonb_agg(elem) into my_items
    from jsonb_array_elements(new_items) elem
    where not (coalesce(elem->>'subTag', '') = any(rec.yonsei_hidden_subtags))
      and (rec.notify_yonsei_categories is null or (elem->>'category') = any(rec.notify_yonsei_categories));

    if my_items is null or jsonb_array_length(my_items) = 0 then
      continue;
    end if;

    brand := email_brand(rec.recipient_id);
    one_no := case when jsonb_array_length(my_items) = 1 then my_items->0->>'no' else null end;
    list_html := (
      select string_agg(
        '<li style="margin-bottom:6px;"><a href="https://kristoffergt.com/?go=notice&amp;no=' || (elem->>'no') || '" style="color:#4F7563;">' || html_escape(elem->>'title') || '</a> <span style="color:#6B6D72;font-size:13px;">(' || html_escape(elem->>'date') || ')</span></li>',
        '')
      from jsonb_array_elements(my_items) elem
    );

    if wants_email_notification(rec.recipient_id, 'yonsei_board') then
      perform net.http_post(
        url := 'https://api.resend.com/emails',
        headers := jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json'),
        body := jsonb_build_object(
          'from', email_from(brand),
          'to', rec.user_email,
          'headers', email_unsubscribe_headers(rec.recipient_id, 'yonsei_board'),
          'subject', 'New Yonsei GSIS notice' || (case when jsonb_array_length(my_items) > 1 then 's' else '' end),
          'html', email_shell(
            'You''re receiving this because notifications are turned on for the Yonsei Official Notices board. Change this anytime in the Yonsei Boards tab.' || email_unsubscribe_footer(rec.recipient_id, 'yonsei_board'),
            '<p style="margin:0 0 14px;">Hi ' || html_escape(coalesce(rec.display_name, 'there')) || ',</p>' ||
            '<p style="margin:0 0 10px;">New on the Yonsei GSIS Official Notices board:</p>' ||
            '<ul style="margin:0 0 4px;padding-left:20px;">' || list_html || '</ul>' ||
            case when one_no is not null
              then email_button('Open the notice', 'https://kristoffergt.com/?go=notice&amp;no=' || one_no)
              else email_button('Open the board', 'https://kristoffergt.com/?go=yonsei-boards') end,
            brand
          )
        )
      );
    end if;

    if wants_in_app_notification(rec.recipient_id, 'yonsei_board') then
      insert into notifications(user_id, type, title, body, params)
      values (
        rec.recipient_id, 'yonsei_board',
        'New Yonsei GSIS notice' || (case when jsonb_array_length(my_items) > 1 then 's' else '' end),
        (select string_agg(elem->>'title', ', ') from jsonb_array_elements(my_items) elem),
        jsonb_build_object('count', jsonb_array_length(my_items)) || case when one_no is not null then jsonb_build_object('article', one_no) else '{}'::jsonb end
      );
    end if;
  end loop;
end;
$$;
