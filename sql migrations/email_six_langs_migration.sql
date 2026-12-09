-- The welcome and account-deletion emails in all six app languages (en, ko,
-- ja, vi, zh-Hans, zh-Hant). Until now a Japanese or Chinese account got the
-- English email, since only ko and vi were read from the stored locale.
-- Also: Korean in the same friendly register as the app (해요체), plainer
-- English, button names exactly as the app writes them, and a sign-in line
-- for Apple accounts (they were told to use a password they do not have).
-- The markup is unchanged.
--
-- The admin copy of a signup now goes to the address in the vault secret
-- 'admin_email' (the repo is public, so the address is not written here).
-- Before running this, copy the address the live function uses into that
-- secret, e.g. select vault.create_secret('<address>', 'admin_email');
-- With no secret the admin copy is skipped and the user's email still goes.

create or replace function public.send_welcome_email()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  api_key text;
  admin_to text;
  user_email text;
  loc text;
  provider text;
  nm text;
  em text;
  subject text;
  title text;
  intro text;
  saved text;
  button_label text;
  signin_note text;
  footer text;
  body_html text;
begin
  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'resend_api_key';
  select decrypted_secret into admin_to from vault.decrypted_secrets where name = 'admin_email';
  select u.email,
         case when u.raw_user_meta_data->>'locale' in ('ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant') then u.raw_user_meta_data->>'locale' else 'en' end,
         coalesce(u.raw_app_meta_data->>'provider', 'email')
    into user_email, loc, provider
    from auth.users u where u.id = new.id;

  if api_key is null or user_email is null then
    return new;
  end if;

  nm := html_escape(coalesce(new.display_name, ''));
  em := html_escape(user_email);

  if loc = 'ko' then
    subject := 'Productivity Tracker에 가입해 주셔서 고마워요';
    title := '가입해 주셔서 고마워요';
    intro := nm || '님, Productivity Tracker에 오신 걸 환영해요. 계정을 바로 쓸 수 있어요.';
    saved := '추가한 내용은 모두 계정에 저장돼요. 로그인한 기기라면 어디서든 볼 수 있어요.';
    button_label := 'Productivity Tracker 열기';
    signin_note := case provider
      when 'google' then '로그인할 때는 <strong>' || em || '</strong> 계정으로 &ldquo;Google로 계속하기&rdquo;를 누르세요.'
      when 'apple' then '로그인할 때는 같은 Apple 계정으로 &ldquo;Apple로 계속하기&rdquo;를 누르세요.'
      else '로그인할 때는 이메일이나 이름과 비밀번호를 입력하세요. 비밀번호가 기억나지 않으면 로그인 화면에서 &ldquo;비밀번호를 잊었나요?&rdquo;를 누르세요.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · 자동으로 보낸 메일이에요. 이 메일에는 답장하지 마세요.';
  elsif loc = 'ja' then
    subject := 'Productivity Trackerにご登録いただきありがとうございます';
    title := 'ご登録ありがとうございます';
    intro := nm || 'さん、Productivity Trackerへようこそ。アカウントはすぐに使えます。';
    saved := '追加した内容はすべてアカウントに保存されます。ログインした端末なら、どこからでも見られます。';
    button_label := 'Productivity Trackerを開く';
    signin_note := case provider
      when 'google' then 'ログインするときは、<strong>' || em || '</strong> で「Googleで続ける」を押してください。'
      when 'apple' then 'ログインするときは、同じApple Accountで「Appleで続ける」を押してください。'
      else 'ログインするときは、メールアドレスか名前とパスワードを入力してください。パスワードを忘れたときは、ログイン画面の「パスワードをお忘れですか？」を押してください。'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · このメールは自動で送信しています。このメールには返信しないでください。';
  elsif loc = 'vi' then
    subject := 'Cảm ơn bạn đã đăng ký Productivity Tracker';
    title := 'Cảm ơn bạn đã đăng ký';
    intro := 'Xin chào ' || nm || ', chào mừng bạn đến với Productivity Tracker. Tài khoản của bạn đã sẵn sàng để sử dụng.';
    saved := 'Mọi thứ bạn thêm đều được lưu vào tài khoản. Bạn có thể xem chúng trên bất kỳ thiết bị nào bạn đăng nhập.';
    button_label := 'Mở Productivity Tracker';
    signin_note := case provider
      when 'google' then 'Để đăng nhập, hãy bấm &ldquo;Tiếp tục với Google&rdquo; bằng tài khoản <strong>' || em || '</strong>.'
      when 'apple' then 'Để đăng nhập, hãy bấm &ldquo;Tiếp tục với Apple&rdquo; bằng cùng tài khoản Apple.'
      else 'Để đăng nhập, hãy nhập email hoặc tên hiển thị và mật khẩu của bạn. Nếu quên mật khẩu, hãy bấm &ldquo;Quên mật khẩu?&rdquo; trên màn hình đăng nhập.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Đây là email tự động. Vui lòng không trả lời email này.';
  elsif loc = 'zh-Hans' then
    subject := '感谢你注册 Productivity Tracker';
    title := '感谢注册';
    intro := nm || '，欢迎使用 Productivity Tracker。你的账号已经可以使用了。';
    saved := '你添加的所有内容都会保存在账号里，在任何登录过的设备上都能看到。';
    button_label := '打开 Productivity Tracker';
    signin_note := case provider
      when 'google' then '登录时，请用 <strong>' || em || '</strong> 点击“通过 Google 继续”。'
      when 'apple' then '登录时，请用同一个 Apple 账户点击“通过 Apple 继续”。'
      else '登录时，请输入邮箱或用户名，再输入密码。忘记密码的话，请在登录页面点击“忘记密码？”。'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · 这是一封自动发送的邮件，请不要直接回复。';
  elsif loc = 'zh-Hant' then
    subject := '感謝你註冊 Productivity Tracker';
    title := '感謝註冊';
    intro := nm || '，歡迎使用 Productivity Tracker。你的帳號已經可以使用了。';
    saved := '你新增的所有內容都會儲存在帳號裡，在任何登入過的裝置上都看得到。';
    button_label := '開啟 Productivity Tracker';
    signin_note := case provider
      when 'google' then '登入時，請用 <strong>' || em || '</strong> 點選「使用 Google 繼續」。'
      when 'apple' then '登入時，請用同一個 Apple 帳號點選「使用 Apple 繼續」。'
      else '登入時，請輸入電子郵件或使用者名稱，再輸入密碼。忘記密碼的話，請在登入畫面點選「忘記密碼？」。'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · 這是自動寄出的郵件，請不要直接回覆。';
  else
    subject := 'Thanks for signing up to Productivity Tracker';
    title := 'Thanks for signing up';
    intro := 'Hi ' || nm || ', and welcome to Productivity Tracker. Your account is ready to use.';
    saved := 'Everything you add is saved to your account. You can see it on any device you sign in on.';
    button_label := 'Open Productivity Tracker';
    signin_note := case provider
      when 'google' then 'To sign in, use &ldquo;Continue with Google&rdquo; with <strong>' || em || '</strong>.'
      when 'apple' then 'To sign in, use &ldquo;Continue with Apple&rdquo; with the same Apple Account.'
      else 'To sign in, use your email or username and your password. If you forget the password, press &ldquo;Forgot password?&rdquo; on the sign-in screen.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · This is an automated message. Please don''t reply to it.';
  end if;

  -- The confirm-signup template's markup, verbatim apart from the text.
  body_html :=
    '<div style="background:#F5F5F6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,''Inter'',Helvetica,Arial,sans-serif;">' ||
      '<div style="max-width:480px;margin:0 auto;background:#ffffff;border:1px solid #E1E1E3;border-radius:12px;overflow:hidden;">' ||
        '<div style="background:#1E1F22;padding:20px 28px;">' ||
          '<img src="https://kristoffergt.com/icon-192.png" width="24" height="24" alt="" style="vertical-align:middle;border-radius:6px;margin-right:8px;display:inline-block;" />' ||
          '<span style="font-family:Georgia,''Noto Serif KR'',serif;color:#F5F5F6;font-size:18px;font-weight:bold;letter-spacing:0.02em;vertical-align:middle;">Productivity Tracker</span>' ||
        '</div>' ||
        '<div style="padding:28px;color:#1E1F22;font-size:15px;line-height:1.65;">' ||
          '<p style="margin:0 0 16px;font-size:20px;font-weight:bold;">' || title || '</p>' ||
          '<p style="margin:0 0 12px;">' || intro || '</p>' ||
          '<p style="margin:0 0 20px;">' || saved || '</p>' ||
          '<div style="margin:0 0 24px;">' ||
            '<a href="https://kristoffergt.com" style="display:inline-block;background:#4F7563;color:#ffffff;text-decoration:none;padding:11px 24px;border-radius:6px;font-size:15px;font-weight:600;">' || button_label || '</a>' ||
          '</div>' ||
          '<p style="margin:0;color:#6B6D72;font-size:13px;">' || signin_note || '</p>' ||
        '</div>' ||
        '<div style="padding:16px 28px;border-top:1px solid #EFEFEF;color:#6B6D72;font-size:12px;">' || footer || '</div>' ||
      '</div>' ||
    '</div>';

  perform net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json'),
    body := jsonb_build_object(
      'from', 'Productivity Tracker <noreply@kristoffergt.com>',
      'to', user_email,
      'subject', subject,
      'html', body_html
    )
  );

  -- The admin copy stays in English and says how and in which language they
  -- signed up.
  if admin_to is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json'),
    body := jsonb_build_object(
      'from', 'Productivity Tracker <noreply@kristoffergt.com>',
      'to', admin_to,
      'subject', 'New signup: ' || coalesce(new.display_name, user_email),
      'html', email_shell(
        'Internal notification: a new account was created.',
        '<p style="margin:0 0 6px;">New account created.</p>' ||
        '<p style="margin:0;color:#6B6D72;">Name: ' || nm || '<br>Email: ' || em ||
        '<br>Signed up with: ' || case provider when 'google' then 'Google' when 'apple' then 'Apple' else 'email' end ||
        '<br>Language: ' || loc || '</p>'
      )
    )
  );

  return new;
end;
$function$;

create or replace function public.send_account_deletion_email(target_user_id uuid, delete_on timestamp with time zone)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  api_key text;
  user_email text;
  loc text;
  nm text;
  d date := (delete_on at time zone 'Asia/Seoul')::date;
  date_text text;
  subject text;
  title text;
  intro text;
  restore text;
  meanwhile text;
  button_label text;
  footer text;
  body_html text;
begin
  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'resend_api_key';
  select u.email,
         case when u.raw_user_meta_data->>'locale' in ('ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant') then u.raw_user_meta_data->>'locale' else 'en' end
    into user_email, loc
    from auth.users u where u.id = target_user_id;
  if api_key is null or user_email is null then
    return;
  end if;
  select html_escape(coalesce(p.display_name, '')) into nm from profiles p where p.id = target_user_id;
  nm := coalesce(nm, '');

  if loc = 'ko' then
    date_text := to_char(d, 'YYYY"년" FMMM"월" FMDD"일"');
    subject := 'Productivity Tracker 계정이 삭제될 예정이에요';
    title := '계정 삭제가 예약됐어요';
    intro := nm || '님, Productivity Tracker 계정과 모든 데이터가 <strong>' || date_text || '</strong>에 완전히 삭제돼요.';
    restore := '마음이 바뀌었거나 직접 요청한 게 아니라면, 그 전에 로그인해서 &ldquo;계정 복구&rdquo;를 누르세요. 모든 내용이 그대로 돌아와요.';
    meanwhile := '그때까지 계정은 다른 사람에게 보이지 않고, 다른 메일도 가지 않아요.';
    button_label := 'Productivity Tracker 열기';
    footer := 'Productivity Tracker · kristoffergt.com · 자동으로 보낸 메일이에요. 이 메일에는 답장하지 마세요.';
  elsif loc = 'ja' then
    date_text := to_char(d, 'YYYY"年"FMMM"月"FMDD"日"');
    subject := 'Productivity Trackerのアカウントは削除される予定です';
    title := 'アカウントの削除が予約されました';
    intro := nm || 'さん、Productivity Trackerのアカウントとすべてのデータは<strong>' || date_text || '</strong>に完全に削除されます。';
    restore := '気が変わった場合や、ご自身で手続きしていない場合は、それまでにログインして「アカウントを復元」を押してください。すべて元どおりに戻ります。';
    meanwhile := 'それまでの間、アカウントはほかの人には表示されません。ほかのメールも届きません。';
    button_label := 'Productivity Trackerを開く';
    footer := 'Productivity Tracker · kristoffergt.com · このメールは自動で送信しています。このメールには返信しないでください。';
  elsif loc = 'vi' then
    date_text := 'ngày ' || to_char(d, 'FMDD') || ' tháng ' || to_char(d, 'FMMM') || ' năm ' || to_char(d, 'YYYY');
    subject := 'Tài khoản Productivity Tracker của bạn sẽ bị xóa';
    title := 'Tài khoản của bạn đã được lên lịch xóa';
    intro := 'Xin chào ' || nm || ', tài khoản Productivity Tracker của bạn và mọi dữ liệu trong đó sẽ bị xóa vĩnh viễn vào <strong>' || date_text || '</strong>.';
    restore := 'Bạn đổi ý, hoặc không phải bạn yêu cầu? Hãy đăng nhập trước ngày đó và chọn &ldquo;Khôi phục tài khoản&rdquo;. Mọi thứ sẽ giữ nguyên như cũ.';
    meanwhile := 'Cho đến lúc đó, tài khoản của bạn bị ẩn với người khác. Bạn cũng sẽ không nhận thêm email nào khác.';
    button_label := 'Mở Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · Đây là email tự động. Vui lòng không trả lời email này.';
  elsif loc = 'zh-Hans' then
    date_text := to_char(d, 'YYYY"年"FMMM"月"FMDD"日"');
    subject := '你的 Productivity Tracker 账号即将删除';
    title := '你的账号已安排删除';
    intro := nm || '，你的 Productivity Tracker 账号和其中的所有内容将在<strong>' || date_text || '</strong>永久删除。';
    restore := '如果你改变了主意，或者这不是你本人的操作，请在此之前登录并点击“恢复我的账号”。所有内容都会原样恢复。';
    meanwhile := '在此之前，其他人看不到你的账号，你也不会再收到其他邮件。';
    button_label := '打开 Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · 这是一封自动发送的邮件，请不要直接回复。';
  elsif loc = 'zh-Hant' then
    date_text := to_char(d, 'YYYY"年"FMMM"月"FMDD"日"');
    subject := '你的 Productivity Tracker 帳號即將刪除';
    title := '你的帳號已排定刪除';
    intro := nm || '，你的 Productivity Tracker 帳號和其中的所有內容將在<strong>' || date_text || '</strong>永久刪除。';
    restore := '如果你改變了主意，或這不是你本人的操作，請在此之前登入並點選「還原我的帳號」。所有內容都會原樣恢復。';
    meanwhile := '在此之前，其他人看不到你的帳號，你也不會再收到其他郵件。';
    button_label := '開啟 Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · 這是自動寄出的郵件，請不要直接回覆。';
  else
    date_text := to_char(d, 'FMDD FMMonth YYYY');
    subject := 'Your Productivity Tracker account will be deleted';
    title := 'Your account is scheduled for deletion';
    intro := 'Hi ' || nm || ', your Productivity Tracker account and everything in it will be deleted for good on <strong>' || date_text || '</strong>.';
    restore := 'Changed your mind, or was this not you? Sign in before then and choose &ldquo;Restore my account&rdquo;. Everything will be exactly as you left it.';
    meanwhile := 'Until then your account is hidden from other people. You will get no other emails from Productivity Tracker.';
    button_label := 'Open Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · This is an automated message. Please don''t reply to it.';
  end if;

  body_html :=
    '<div style="background:#F5F5F6;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,''Inter'',Helvetica,Arial,sans-serif;">' ||
      '<div style="max-width:480px;margin:0 auto;background:#ffffff;border:1px solid #E1E1E3;border-radius:12px;overflow:hidden;">' ||
        '<div style="background:#1E1F22;padding:20px 28px;">' ||
          '<img src="https://kristoffergt.com/icon-192.png" width="24" height="24" alt="" style="vertical-align:middle;border-radius:6px;margin-right:8px;display:inline-block;" />' ||
          '<span style="font-family:Georgia,''Noto Serif KR'',serif;color:#F5F5F6;font-size:18px;font-weight:bold;letter-spacing:0.02em;vertical-align:middle;">Productivity Tracker</span>' ||
        '</div>' ||
        '<div style="padding:28px;color:#1E1F22;font-size:15px;line-height:1.65;">' ||
          '<p style="margin:0 0 16px;font-size:20px;font-weight:bold;">' || title || '</p>' ||
          '<p style="margin:0 0 12px;">' || intro || '</p>' ||
          '<p style="margin:0 0 20px;">' || restore || '</p>' ||
          '<div style="margin:0 0 24px;">' ||
            '<a href="https://kristoffergt.com" style="display:inline-block;background:#4F7563;color:#ffffff;text-decoration:none;padding:11px 24px;border-radius:6px;font-size:15px;font-weight:600;">' || button_label || '</a>' ||
          '</div>' ||
          '<p style="margin:0;color:#6B6D72;font-size:13px;">' || meanwhile || '</p>' ||
        '</div>' ||
        '<div style="padding:16px 28px;border-top:1px solid #EFEFEF;color:#6B6D72;font-size:12px;">' || footer || '</div>' ||
      '</div>' ||
    '</div>';

  perform net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json'),
    body := jsonb_build_object(
      'from', 'Productivity Tracker <noreply@kristoffergt.com>',
      'to', user_email,
      'subject', subject,
      'html', body_html
    )
  );
end;
$function$;
