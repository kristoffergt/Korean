# The iPhone app

A SwiftUI shell around the site. The site itself (`index.html`) runs in one
web view and stays in charge of everything it already does; the app adds what
only a native app can:

- **The system's tab bar**, following the page's tabs (which are shown, their
  names, their marks, the language and the theme). The page's own floating
  bar is not drawn inside the app. Pressing the open tab again scrolls the
  page to its top. It is never scaled (shrinking it with the page hung the
  app on a real iPhone): scrolled down, it fades out and a small glass pill
  with the open tab's mark and name stands in for it (`MiniBar`, from the
  page's `barMini` message, one per change of direction); pressing the pill
  brings the bar back (`barGrow` to the page). The bar steps aside while a
  dialog, the settings pages, the notifications page or the full-size chat
  cover the page.
- **Google sign-in** in the system's sign-in sheet (Google refuses to sign in
  inside an app's web view). The page asks Google itself for an ID token, as
  the website's own Google button does, so Google's screen names
  kristoffergt.com and not Supabase's address. The sheet ends on
  `/app-auth.html`, which hands the answer to `kristoffergt://auth`; the app
  gives it back to the page, which checks it and signs in with it.
- **Reminders** as the phone's own notifications: to-do reminders, the
  reminders written to the app in chat, and the reminders on calendar events
  you follow, for the next 35 days (iOS keeps at most 64 waiting, the app
  keeps 60). Pressing one opens the to-dos, the chat with the app, or the
  calendar on that day.
- **Widgets** (home screen and lock screen), drawn in the site's own colours
  and parts: Day, Up next, Week, Five weeks, To-do list, Today (study time
  against the goal), Year, and on iOS 27 Overview, a whole home screen page.
  Finished to-dos stay on, crossed out and greyed, under the open ones, and
  the calendars show each day's to-dos as one chip, done of all (green once
  all are done). They read a short summary the page writes into the app
  group whenever something changes, and move on to the next day by
  themselves at midnight. Hold a widget and choose **Edit Widget** to set
  what it shows:
  - To-do list: Today, Tomorrow, This week, This month, This year or Upcoming.
  - Day: the to-dos on or off, and the finished ones on or off.
  - Week and Five weeks: the to-dos on or off (off = events only).
  - Overview: the study time, the month, Up next and the week each on or off,
    and two lists (any of the above, or none).
- **Trip widgets**, for the trip running now (or else the next one):
  - Today's plan: today's stops in the plan's order with the day's bookings
    (check-out, a train). Pressing a stop's circle ticks it as visited, for
    anyone allowed to change the plan. The widget cannot reach the server, so
    the tick waits in the app group until the app is next open, when the page
    sends it. The next stop has Directions, which opens Google Maps through
    the app (`kristoffergt://directions`). The small and lock screen sizes
    show the next stop alone, and pressing them opens its directions.
  - Trip countdown: the days until the trip on its cover picture (the app
    keeps a small copy of the cover in the app group), then which day of the
    trip it is. Pressing it opens the trip's plan (`go=trip&trip=<id>`).
- **A lock screen picture** (the Shortcuts action **Make Lock Screen
  Picture**). The lock screen only takes small widgets, so a bigger calendar
  goes on as the wallpaper: the action draws the calendar and to-dos over a
  photo at the phone's own size, below the clock. Layouts: Month and to-do
  lists, Week and today, Year and five weeks, Today and to-do lists, Next
  class and today, Trip countdown and today's plan, Study week and to-do
  lists, Countdowns and upcoming events, Build your own, or A different one
  each time (each run shows the next of the layouts picked; one with nothing
  of its own to show, the trip one between trips, passes its turn; with
  none picked, the first four take turns). Build your own takes a top piece
  (Month and up next, Five weeks, Week, Year, Today or None), the two lists
  in one panel, an extra piece (Next class, Countdowns, Trip countdown,
  TOPIK countdown, Next deadline, Upcoming events, Study time this week,
  Today's trip plan) and their order. Every layout also takes the panels'
  colours, how see-through they are, the text size, an accent colour in the
  green's place, where the panels sit (filling the space, or high, in the
  middle or low), and whether to leave room for the lock screen's own
  widgets under the clock. The TOPIK countdown needs TOPIK switched on on
  the site (the page then sends the next test day as `topik`).
- **Face ID lock** (Settings > Appearance > iPhone App), asking again after
  two minutes away.
- The **badge** on the icon (unread notifications and messages), **haptics**
  (the page's own buzzes, a ticked to-do, a row about to be swiped away),
  native alert/confirm/prompt dialogs, downloads handed to the share sheet,
  "Save as PDF" through the print sheet, other sites in an in-app Safari view,
  and an offline screen with Try again (also when iOS ended the page and it
  cannot load again).

## Running it

1. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and put
   your team id in it (Xcode > Settings > Accounts shows it). That file is
   not committed.
2. Open `Tracker.xcodeproj`, pick the Tracker scheme and a simulator or your
   iPhone, and run.

A **Debug** build on the **Simulator** loads `http://localhost:8765/`, so
serve the repository there first:

```sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory ..
```

A Debug build on a phone, and every Release build, loads
`https://kristoffergt.com/`. To point a build somewhere else, turn on the
`-TRBaseURL` argument in the scheme (Product > Scheme > Edit Scheme > Run >
Arguments) and change its address.

Those builds also list the site as the app's bound domains
(`TR_APP_BOUND_DOMAINS`), which lets the site's service worker run in the
app: once the app has been opened online, it opens without a connection from
the stored copy of the page, and the to-do list works there (changes wait on
the phone and are sent when the connection is back). A phone build pointed at
another address with `-TRBaseURL` needs that address in the list as well, or
the bridge does not run on it.

In a Debug build, the argument `-TRDrawLockPictures YES` draws every layout
of the lock screen picture from the widgets' sample day (with some Build your
own mixes and the look options on a made-up photo), dark and light, into
the app's `Documents/LockPictures` folder (on a simulator:
`xcrun simctl get_app_container booted com.kristoffergt.tracker data`).

Google sign-in needs `/app-auth.html` to be live on the site (it is the page
the sign-in sheet ends on), also when the app is pointed at a local server,
and `https://kristoffergt.com/app-auth.html` among the **Authorized redirect
URIs** of the site's web OAuth client in Google Cloud (APIs & Services >
Credentials). A provider that goes through Supabase instead also needs that
address in Supabase > Authentication > URL Configuration > Redirect URLs.

## Putting the picture on the lock screen

In Shortcuts, Automation > New Automation > Time of Day, pick a time and
Repeat Daily, Run Immediately, then add:

1. Make Lock Screen Picture: a layout, the lists. Leave Photo empty: the
   action then uses the photo chosen in the app (the page sends
   `lockPhoto {action: "pick"}`, and the app shows the Photos picker and keeps
   a screen-sized JPEG in the app group). Shortcuts' own Photo field opens
   Files; a Find Photos action before it can still hand one in. With no photo
   the picture is drawn on the site's soft green.
2. Set Wallpaper Photo: the picture, on the Lock Screen of the wallpaper you
   use, with Show Preview and Crop to Subject turned off.

The wallpaper is only as fresh as the last run, so make several automations
(for example 06:00, 12:00, 18:00), each with its own layout, or one layout of
A different one each time. The app has to have been opened once after it is
installed before Shortcuts lists the action.

## Fonts in the widgets

The widgets use Inter, Noto Serif KR and Space Grotesk when their files are in
the widget target, and the phone's own faces otherwise. To use the site's
faces, add the `.ttf`/`.otf` files (all three are under the SIL Open Font
License) to `TrackerWidget/` with their licence; nothing else has to change.

## How the page and the app talk

Before the page's first line runs, the app defines `window.trackerNative`
(`platform: 'ios'`, `post(type, data)`). The page checks it once (`IN_APP` in
`index.html`), adds `in-app` to `<html>`, and from then on posts messages:
`hello`, `tabs`, `tab`, `theme`, `lang`, `chrome`, `barScale`, `haptic`, `oauth`,
`reminders`, `today`, `badge`, `setLock`, `askNotifications`, `openSettings`,
`share`, `print`. The app answers through `window.trackerShell.receive`
with `tab`, `reselect`, `go`, `oauthResult`, `oauthCancel`, `settings`, `insets`,
`printed`, `resume` and `resync`. Messages are taken only from the main frame
of the site's own pages.

## Known limits

- A reminder for something finished on another device still goes off on this
  phone until the app has been opened again (the app learns about changes
  from the page).
- If web push is also on for the same account on another device, both remind.
- Event reminders count back from the event's start on the phone's clock,
  08:00 for an event with no time, as the server's own reminders do.

## Sign in with Apple

The app asks the system for Apple's sign-in sheet (`AppleSignIn` in
`AuthSession.swift`, capability in `Tracker.entitlements`) with the nonce hash
the page sends (`appleSignIn`), and hands the identity token back to the page
(`appleResult`), which signs in to Supabase with it. The website uses Apple's
own script with the Services ID `com.kristoffergt.web`. Supabase's Apple
provider lists `com.kristoffergt.web,com.kristoffergt.tracker` as Client IDs;
no secret is needed for ID tokens. The page shows Apple's button in the app
only from bridge version 2 on. Still to do before the App Store: revoke
Apple's tokens when an account is deleted (needs the sign-in key on the
server).

## Push notifications

Once notifications are allowed, the app asks Apple for its device token
(`Push.swift`, on every launch and return) and hands it to the page
(`apnsToken`). The page registers it for the signed-in account with
`register_app_push`, together with the wording, language and time zone the
server should write each push in (the same strings the website's service
worker gets), and sends one test push the first time Apple accepts a token.
Signing out unregisters it. `send-push` sends each notification through Apple
(`supabase/functions/send-push/apns.ts`) as well as by web push, except
reminders: the app sets those on the phone itself (`Reminders.swift`), to the
minute and offline, so they would arrive twice. A pressed push opens what it is
about (`notif=<id>`, as on the web).

The server needs three Edge Function secrets, set in the Supabase dashboard:
`APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_PRIVATE_KEY` (the whole `.p8` file from
an APNs key, Sandbox & Production). Builds run from Xcode reach Apple's
sandbox; TestFlight and App Store builds reach production, and a token only
works for the one it was made in (`Push.env`).

## TestFlight

`Shared/PrivacyInfo.xcprivacy` (copied into the app and the widget) gives the
reasons for `UserDefaults`, which App Store Connect requires; the app answers
the encryption question itself (`ITSAppUsesNonExemptEncryption = NO`).

1. App Store Connect > Apps > + > New App: iOS, a name nobody else has taken
   (it can change until release), primary language, bundle ID
   `com.kristoffergt.tracker`, any SKU.
2. Xcode: choose Any iOS Device (arm64), Product > Archive, then Distribute
   App > App Store Connect > Upload. Let Xcode manage the version and build
   number; every upload needs a new build number.
3. When the build has been processed: TestFlight > Internal Testing > add
   testers. An internal tester must first be a user of the team (Users and
   Access, any role), with the Apple Account they use on their iPhone.

## Later

- **More universal links**: the app already opens `kristoffergt.com/?go=...`
  and `/?notif=...` (the emails' links; `applinks:kristoffergt.com` in the
  entitlements, `/.well-known/apple-app-site-association` on the site, from
  build 5). `/f/` file links could be added to the file's components, and the
  sign-in sheet could end on an https address instead of `kristoffergt://`.
