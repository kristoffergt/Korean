-- ============================================================================
-- Push to the iPhone app (Apple Push Notification service), beside the Web
-- Push that push_notifications_migration.sql set up.
--
-- The app hands the page its device token; the page registers it here
-- (register_app_push) with the wording the push should use in the phone's
-- own language, the same strings it hands the website's service worker, so
-- the send-push edge function can write each push the way the phone would.
-- A token belongs to one phone and follows whoever is signed in on it, so
-- registering moves it to the caller (hence an RPC rather than an upsert,
-- which RLS would refuse for a row another account holds). Signing out
-- unregisters it.
--
-- push_config gains the provider token send-push signs for Apple (an ES256
-- JWT, good for an hour). Apple refuses a new one more often than every 20
-- minutes, and the edge function starts cold often, so it is kept here and
-- reused for 50 minutes rather than made per start.
--
-- Safe to re-run.
-- ============================================================================

CREATE TABLE IF NOT EXISTS app_push_devices (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token text NOT NULL UNIQUE CHECK (token ~ '^[0-9a-f]{64,200}$'),
  env text NOT NULL CHECK (env IN ('sandbox', 'production')),
  lang text NOT NULL DEFAULT 'en' CHECK (lang IN ('en', 'ko', 'vi')),
  tz text CHECK (char_length(tz) <= 64),
  strings jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (pg_column_size(strings) <= 8192),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  last_success_at timestamptz
);
CREATE INDEX IF NOT EXISTS app_push_devices_user_idx ON app_push_devices(user_id);
ALTER TABLE app_push_devices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON app_push_devices FROM anon, authenticated;
GRANT SELECT, DELETE ON app_push_devices TO authenticated;

DROP POLICY IF EXISTS "app_push_devices_select_own" ON app_push_devices;
CREATE POLICY "app_push_devices_select_own" ON app_push_devices FOR SELECT
  TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "app_push_devices_delete_own" ON app_push_devices;
CREATE POLICY "app_push_devices_delete_own" ON app_push_devices FOR DELETE
  TO authenticated USING (user_id = auth.uid());

CREATE OR REPLACE FUNCTION register_app_push(p_token text, p_env text, p_lang text, p_tz text, p_strings jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not signed in';
  END IF;
  INSERT INTO app_push_devices (user_id, token, env, lang, tz, strings)
  VALUES (auth.uid(), lower(p_token), p_env,
          CASE WHEN p_lang IN ('en', 'ko', 'vi') THEN p_lang ELSE 'en' END,
          left(p_tz, 64), coalesce(p_strings, '{}'::jsonb))
  ON CONFLICT (token) DO UPDATE
    SET user_id = excluded.user_id, env = excluded.env, lang = excluded.lang,
        tz = excluded.tz, strings = excluded.strings, updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION unregister_app_push(p_token text)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  DELETE FROM app_push_devices WHERE token = lower(p_token) AND user_id = auth.uid();
$$;

REVOKE ALL ON FUNCTION register_app_push(text, text, text, text, jsonb) FROM public;
REVOKE ALL ON FUNCTION unregister_app_push(text) FROM public;
GRANT EXECUTE ON FUNCTION register_app_push(text, text, text, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION unregister_app_push(text) TO authenticated;

ALTER TABLE push_config ADD COLUMN IF NOT EXISTS apns_jwt text;
ALTER TABLE push_config ADD COLUMN IF NOT EXISTS apns_jwt_at timestamptz;
