-- ============================================================================
-- The job board gets postings from outside the Yonsei CDC board: jobs open to
-- international students in Korea from Study in Korea (NIIED), GCF, MOFA's
-- international-organisation recruitment centre, UNDP Seoul, IVI, GGGI and
-- UN Careers. The edge function fetch-jobboard-sources reads them (daily from
-- pg_cron below, and when a core member presses Update) and keeps them in the
-- same table as the CDC rows, so the page lists, filters, sorts and pages
-- them together.
--
-- yonsei_jobboard_items gains:
--   source         'cdc' for every existing row (the default) and for every
--                  row the CDC ingest adds later; otherwise the source's key.
--   source_id      the posting's id on its own site (NULL for CDC rows,
--                  whose idx already is the board's article number).
--   company, location   shown on the row when the source gives them.
--   last_listed_at when the fetch last saw the posting listed.
--   delisted_at    set when a source stops listing a posting (cleared if it
--                  comes back). The row stays, as closed CDC rows do; the
--                  page leaves delisted rows out.
-- Outside rows use NEGATIVE idx values (a hash of source + source_id, made
-- in the function), so they can never meet the CDC board's positive article
-- numbers, and jobboard_items_seen (FK on idx) works for them unchanged.
--
-- Notifications: nothing on this table notifies anyone. There is no trigger
-- on it and no database function reads it (checked 8 Dec 2026);
-- notify-yonsei-board watches the public notices board (yonsei_boards*),
-- instagram-post-signal only writes jobboard_instagram_signal. So the first
-- fill (~650 rows) and every later run are silent. Keep it that way: a
-- per-row notification trigger added here later must skip source <> 'cdc'.
--
-- jobboard_fetch_runs: one row per run (who called, when, what each source
-- did). Only the function's service-role client touches it (RLS on, no
-- policies). The function refuses to start a new run within 10 minutes of
-- the last one.
--
-- check_jobboard_sources_secret(text): the cron job proves itself with a
-- secret kept only in Vault ('jobboard_sources_cron_secret'), created here
-- from random bytes if it is not there yet, so it never appears in any file.
-- Callable by service_role only.
--
-- Additive and safe to run twice. The live page (select '*') keeps working:
-- the new columns have defaults or are nullable, and existing columns keep
-- their NOT NULL rules (the function always fills them).
-- ============================================================================

ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'cdc';
ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS source_id text;
ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS company text;
ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS location text;
ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS last_listed_at timestamptz;
ALTER TABLE yonsei_jobboard_items ADD COLUMN IF NOT EXISTS delisted_at timestamptz;

ALTER TABLE yonsei_jobboard_items DROP CONSTRAINT IF EXISTS yonsei_jobboard_items_source_check;
ALTER TABLE yonsei_jobboard_items ADD CONSTRAINT yonsei_jobboard_items_source_check
  CHECK (source IN ('cdc', 'sik', 'gcf', 'mofa', 'undp', 'ivi', 'gggi', 'uncareers'));

CREATE UNIQUE INDEX IF NOT EXISTS yonsei_jobboard_items_source_id_key
  ON yonsei_jobboard_items (source, source_id) WHERE source_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS yonsei_jobboard_items_source_idx ON yonsei_jobboard_items (source);

CREATE TABLE IF NOT EXISTS jobboard_fetch_runs (
  id bigserial PRIMARY KEY,
  caller text NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  result jsonb
);
ALTER TABLE jobboard_fetch_runs ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS jobboard_fetch_runs_started_idx ON jobboard_fetch_runs (started_at DESC);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'jobboard_sources_cron_secret') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'jobboard_sources_cron_secret');
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION check_jobboard_sources_secret(provided text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  expected text;
BEGIN
  SELECT decrypted_secret INTO expected
  FROM vault.decrypted_secrets
  WHERE name = 'jobboard_sources_cron_secret';

  RETURN expected IS NOT NULL AND provided IS NOT NULL AND provided = expected;
END;
$function$;

REVOKE EXECUTE ON FUNCTION check_jobboard_sources_secret(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION check_jobboard_sources_secret(text) TO service_role;

-- Daily at 21:30 UTC = 06:30 in Korea, before anyone opens the board.
-- The timeout covers the whole run (the slowest source pages ~66 times).
SELECT cron.unschedule('fetch-jobboard-sources')
WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'fetch-jobboard-sources');
SELECT cron.schedule(
  'fetch-jobboard-sources',
  '30 21 * * *',
  $cron$
    SELECT net.http_post(
      url := 'https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/fetch-jobboard-sources',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'X-Cron-Secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'jobboard_sources_cron_secret')
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 150000
    );
  $cron$
);
