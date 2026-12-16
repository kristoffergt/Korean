-- The public trip page also gets each entry's English name (16 Dec, his OK), so a visitor reading
-- /trip.html in English sees it (trip.html nameOf: title_en in English when set, else title).
-- Same function as before with 'title_en' added to stops and bookings; grants are kept by
-- CREATE OR REPLACE.
CREATE OR REPLACE FUNCTION public.trip_public(p_slug text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'trip', jsonb_build_object(
      'name', v.name, 'date_start', v.date_start, 'date_end', v.date_end,
      'destination', v.destination, 'time_zone', v.time_zone, 'cover_url', v.cover_url),
    'stops', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id, 'day', s.day, 'sort_order', s.sort_order, 'title', s.title, 'title_en', s.title_en, 'note', s.note,
        'place_id', s.place_id, 'lat', s.lat, 'lng', s.lng, 'start_time', s.start_time,
        'duration_min', s.duration_min, 'leg_mode', s.leg_mode, 'visited', s.visited_at is not null)
        order by s.day, s.sort_order)
      from trip_stops s where s.vacation_id = v.id and s.day is not null and s.alt_of is null), '[]'::jsonb),
    'bookings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind', b.kind, 'title', b.title, 'title_en', b.title_en, 'starts_at', b.starts_at, 'ends_at', b.ends_at,
        'from_text', b.from_text, 'to_text', b.to_text)
        order by b.starts_at nulls last)
      from trip_bookings b where b.vacation_id = v.id), '[]'::jsonb))
  from trip_share_links l join vacations v on v.id = l.vacation_id
  where l.slug = p_slug and char_length(p_slug) = 32;
$function$;
