-- The welcome and account-deletion emails in five more languages (10 Dec 2026):
-- French, German, Spanish, Indonesian and Malay, the languages the app gained
-- the same day. Each was translated and then read by a native-review agent.
-- The functions are the live ones (identical to email_six_langs_migration.sql)
-- with one branch per new language before the English one, and the stored
-- locale list widened. Month names come from arrays, since to_char's month
-- names follow the server's lc_time (English). French writes the 1st as 1er.
-- register_app_push keeps the five languages instead of turning them into
-- English, so the iPhone app's pushes are worded in them too.
-- Grants are unchanged (create or replace keeps them).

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
         case when u.raw_user_meta_data->>'locale' in ('ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant', 'fr', 'de', 'es', 'id', 'ms') then u.raw_user_meta_data->>'locale' else 'en' end,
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
  elsif loc = 'fr' then
    subject := 'Merci de votre inscription à Productivity Tracker';
    title := 'Merci de votre inscription';
    intro := 'Bonjour ' || nm || ', bienvenue sur Productivity Tracker. Votre compte est prêt.';
    saved := 'Tout ce que vous ajoutez est enregistré dans votre compte. Vous le retrouverez sur tous les appareils où vous vous connectez.';
    button_label := 'Ouvrir Productivity Tracker';
    signin_note := case provider
      when 'google' then 'Pour vous connecter, choisissez &laquo;&nbsp;Continuer avec Google&nbsp;&raquo; et utilisez <strong>' || em || '</strong>.'
      when 'apple' then 'Pour vous connecter, choisissez &laquo;&nbsp;Continuer avec Apple&nbsp;&raquo; et utilisez le même Compte Apple.'
      else 'Pour vous connecter, utilisez votre e-mail ou votre nom d''utilisateur et votre mot de passe. Si vous oubliez le mot de passe, appuyez sur &laquo;&nbsp;Mot de passe oublié&nbsp;?&nbsp;&raquo; sur l''écran de connexion.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Ceci est un message automatique. Merci de ne pas y répondre.';
  elsif loc = 'de' then
    subject := 'Danke für deine Registrierung bei Productivity Tracker';
    title := 'Danke für deine Registrierung';
    intro := 'Hallo ' || nm || ', willkommen bei Productivity Tracker. Dein Konto ist startklar.';
    saved := 'Alles, was du hinzufügst, wird in deinem Konto gespeichert. Du siehst es auf jedem Gerät, auf dem du dich anmeldest.';
    button_label := 'Productivity Tracker öffnen';
    signin_note := case provider
      when 'google' then 'Melde dich über &bdquo;Mit Google fortfahren&ldquo; mit <strong>' || em || '</strong> an.'
      when 'apple' then 'Melde dich über &bdquo;Mit Apple fortfahren&ldquo; mit demselben Apple Account an.'
      else 'Zum Anmelden nutze deine E-Mail-Adresse oder deinen Benutzernamen und dein Passwort. Falls du das Passwort vergisst, wähle auf dem Anmeldebildschirm &bdquo;Passwort vergessen?&ldquo;.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Dies ist eine automatische Nachricht. Bitte antworte nicht darauf.';
  elsif loc = 'es' then
    subject := 'Gracias por registrarte en Productivity Tracker';
    title := 'Gracias por registrarte';
    intro := 'Hola, ' || nm || '. Te damos la bienvenida a Productivity Tracker. Tu cuenta ya está lista.';
    saved := 'Todo lo que añades se guarda en tu cuenta. Puedes verlo en cualquier dispositivo en el que inicies sesión.';
    button_label := 'Abrir Productivity Tracker';
    signin_note := case provider
      when 'google' then 'Para iniciar sesión, elige &laquo;Continuar con Google&raquo; y usa <strong>' || em || '</strong>.'
      when 'apple' then 'Para iniciar sesión, elige &laquo;Continuar con Apple&raquo; y usa la misma Cuenta de Apple.'
      else 'Para iniciar sesión, usa tu correo o nombre de usuario y tu contraseña. Si olvidas la contraseña, pulsa &laquo;¿Olvidaste la contraseña?&raquo; en la pantalla de inicio de sesión.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Este es un mensaje automático. No respondas a este correo.';
  elsif loc = 'id' then
    subject := 'Terima kasih sudah mendaftar di Productivity Tracker';
    title := 'Terima kasih sudah mendaftar';
    intro := 'Halo ' || nm || ', selamat datang di Productivity Tracker. Akun Anda sudah siap digunakan.';
    saved := 'Semua yang Anda tambahkan tersimpan di akun Anda. Anda bisa melihatnya di perangkat mana pun tempat Anda masuk.';
    button_label := 'Buka Productivity Tracker';
    signin_note := case provider
      when 'google' then 'Untuk masuk, pilih &ldquo;Lanjutkan dengan Google&rdquo; dan gunakan <strong>' || em || '</strong>.'
      when 'apple' then 'Untuk masuk, pilih &ldquo;Lanjutkan dengan Apple&rdquo; dan gunakan Akun Apple yang sama.'
      else 'Untuk masuk, gunakan email atau nama pengguna dan kata sandi Anda. Jika lupa kata sandi, tekan &ldquo;Lupa kata sandi?&rdquo; di layar masuk.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Ini adalah pesan otomatis. Mohon jangan membalasnya.';
  elsif loc = 'ms' then
    subject := 'Terima kasih kerana mendaftar dengan Productivity Tracker';
    title := 'Terima kasih kerana mendaftar';
    intro := 'Hai ' || nm || ', selamat datang ke Productivity Tracker. Akaun anda sudah sedia untuk digunakan.';
    saved := 'Semua yang anda tambah disimpan dalam akaun anda. Anda boleh melihatnya pada mana-mana peranti yang anda gunakan untuk log masuk.';
    button_label := 'Buka Productivity Tracker';
    signin_note := case provider
      when 'google' then 'Untuk log masuk, pilih &ldquo;Teruskan dengan Google&rdquo; dan gunakan <strong>' || em || '</strong>.'
      when 'apple' then 'Untuk log masuk, pilih &ldquo;Teruskan dengan Apple&rdquo; dan gunakan Akaun Apple yang sama.'
      else 'Untuk log masuk, gunakan e-mel atau nama pengguna dan kata laluan anda. Jika anda terlupa kata laluan, tekan &ldquo;Lupa kata laluan?&rdquo; pada skrin log masuk.'
    end;
    footer := 'Productivity Tracker · kristoffergt.com · Ini mesej automatik. Sila jangan balas mesej ini.';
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
         case when u.raw_user_meta_data->>'locale' in ('ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant', 'fr', 'de', 'es', 'id', 'ms') then u.raw_user_meta_data->>'locale' else 'en' end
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
  elsif loc = 'fr' then
    date_text := case when extract(day from d) = 1 then '1er' else to_char(d, 'FMDD') end || ' ' || (array['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'])[extract(month from d)::int] || ' ' || to_char(d, 'YYYY');
    subject := 'Votre compte Productivity Tracker va être supprimé';
    title := 'La suppression de votre compte est programmée';
    intro := 'Bonjour ' || nm || ', votre compte Productivity Tracker et tout son contenu seront supprimés définitivement le <strong>' || date_text || '</strong>.';
    restore := 'Vous avez changé d''avis, ou ce n''était pas vous&nbsp;? Connectez-vous avant cette date et choisissez &laquo;&nbsp;Restaurer mon compte&nbsp;&raquo;. Vous retrouverez tout exactement comme vous l''avez laissé.';
    meanwhile := 'D''ici là, les autres ne voient plus votre compte. Vous ne recevrez aucun autre e-mail de Productivity Tracker.';
    button_label := 'Ouvrir Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · Ceci est un message automatique. Merci de ne pas y répondre.';
  elsif loc = 'de' then
    date_text := to_char(d, 'FMDD') || '. ' || (array['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'])[extract(month from d)::int] || ' ' || to_char(d, 'YYYY');
    subject := 'Dein Konto bei Productivity Tracker wird gelöscht';
    title := 'Dein Konto ist zur Löschung vorgemerkt';
    intro := 'Hallo ' || nm || ', dein Konto bei Productivity Tracker und alles darin werden am <strong>' || date_text || '</strong> endgültig gelöscht.';
    restore := 'Du hast es dir anders überlegt, oder das warst gar nicht du? Melde dich vorher an und wähle &bdquo;Mein Konto wiederherstellen&ldquo;. Dann ist alles genau so, wie du es hinterlassen hast.';
    meanwhile := 'Bis dahin ist dein Konto für andere nicht sichtbar. Du bekommst keine weiteren E-Mails von Productivity Tracker.';
    button_label := 'Productivity Tracker öffnen';
    footer := 'Productivity Tracker · kristoffergt.com · Dies ist eine automatische Nachricht. Bitte antworte nicht darauf.';
  elsif loc = 'es' then
    date_text := to_char(d, 'FMDD') || ' de ' || (array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'])[extract(month from d)::int] || ' de ' || to_char(d, 'YYYY');
    subject := 'Tu cuenta de Productivity Tracker se eliminará';
    title := 'La eliminación de tu cuenta está programada';
    intro := 'Hola, ' || nm || '. Tu cuenta de Productivity Tracker y todo lo que contiene se eliminarán de forma definitiva el <strong>' || date_text || '</strong>.';
    restore := '¿Has cambiado de opinión o no has sido tú? Inicia sesión antes de esa fecha y elige &laquo;Restaurar mi cuenta&raquo;. Todo estará tal y como lo dejaste.';
    meanwhile := 'Hasta entonces, tu cuenta está oculta para los demás. No recibirás más correos de Productivity Tracker.';
    button_label := 'Abrir Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · Este es un mensaje automático. No respondas a este correo.';
  elsif loc = 'id' then
    date_text := to_char(d, 'FMDD') || ' ' || (array['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'])[extract(month from d)::int] || ' ' || to_char(d, 'YYYY');
    subject := 'Akun Productivity Tracker Anda akan dihapus';
    title := 'Akun Anda dijadwalkan untuk dihapus';
    intro := 'Halo ' || nm || ', akun Productivity Tracker Anda beserta seluruh isinya akan dihapus permanen pada <strong>' || date_text || '</strong>.';
    restore := 'Berubah pikiran, atau ini bukan Anda? Masuklah sebelum tanggal tersebut dan pilih &ldquo;Pulihkan akun saya&rdquo;. Semuanya akan kembali persis seperti yang Anda tinggalkan.';
    meanwhile := 'Sampai saat itu, akun Anda disembunyikan dari orang lain. Anda tidak akan menerima email lain dari Productivity Tracker.';
    button_label := 'Buka Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · Ini adalah pesan otomatis. Mohon jangan membalasnya.';
  elsif loc = 'ms' then
    date_text := to_char(d, 'FMDD') || ' ' || (array['Januari', 'Februari', 'Mac', 'April', 'Mei', 'Jun', 'Julai', 'Ogos', 'September', 'Oktober', 'November', 'Disember'])[extract(month from d)::int] || ' ' || to_char(d, 'YYYY');
    subject := 'Akaun Productivity Tracker anda akan dipadam';
    title := 'Akaun anda dijadualkan untuk dipadam';
    intro := 'Hai ' || nm || ', akaun Productivity Tracker anda dan semua kandungannya akan dipadam secara kekal pada <strong>' || date_text || '</strong>.';
    restore := 'Berubah fikiran, atau ini bukan anda? Log masuk sebelum tarikh itu dan pilih &ldquo;Pulihkan akaun saya&rdquo;. Semuanya akan kekal seperti yang anda tinggalkan.';
    meanwhile := 'Sehingga itu, akaun anda disembunyikan daripada orang lain. Anda tidak akan menerima e-mel lain daripada Productivity Tracker.';
    button_label := 'Buka Productivity Tracker';
    footer := 'Productivity Tracker · kristoffergt.com · Ini mesej automatik. Sila jangan balas mesej ini.';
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

create or replace function public.register_app_push(p_token text, p_env text, p_lang text, p_tz text, p_strings jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  insert into app_push_devices (user_id, token, env, lang, tz, strings)
  values (auth.uid(), lower(p_token), p_env,
          case when p_lang in ('en', 'ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant', 'fr', 'de', 'es', 'id', 'ms') then p_lang else 'en' end,
          left(p_tz, 64), coalesce(p_strings, '{}'::jsonb))
  on conflict (token) do update
    set user_id = excluded.user_id, env = excluded.env, lang = excluded.lang,
        tz = excluded.tz, strings = excluded.strings, updated_at = now();
end;
$function$;
