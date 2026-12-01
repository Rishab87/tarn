# Calendar, Reminders and Notes

Three connectors built into Tarn. No account, no server, nothing to install. Each is off until
the person turns it on: in onboarding, on the one-time card people updating see, or in
Settings → Connectors → Built in. macOS is asked for its permission at that moment, never at
launch.

| Connector | Through | Tools (the model sees) |
|---|---|---|
| Calendar | EventKit | `calendar_events` (read a span), `calendar_add` |
| Reminders | EventKit | `reminders_list`, `reminder_add`, `reminder_done` |
| Notes | Notes' scripting, run by `osascript` with a fixed script; what the model asks for travels as arguments | `notes_search`, `note_read`, `note_add` |

Code: `Tarn/Services/LocalApps/` (stores, switches, dates), `Tarn/Services/Tools/LocalAppTools.swift`
(tools), `Tarn/Views/Settings/BuiltInConnectors.swift` (rows, onboarding step, card).

## Rules the code keeps

- **The Mac works out dates.** Tools take the person's words ("next Thursday at 3") and
  `When` resolves them against the time the message was sent, in the Mac's time zone, with
  macOS's own conventions (a weekday alone is the next one; "next Thursday" is next week's;
  a bare hour 1–7 is afternoon, 8–12 morning). Vague words ("later", "sometime", "or",
  "before"), two different days, a past time, a date that doesn't exist or a number date that
  reads two ways (4/5) come back as a question for the model to ask.
- **Only the person's own words.** An add refuses a day, date, number or "next/this" that isn't
  in the person's last three messages, so the model can't invent a time.
- **Nothing is written without a card.** Every add and every "mark done" is worked out in full
  first, shown on a card with the title, the resolved time in the Mac's own format and the
  calendar, list or folder, and written exactly as shown. The card has no "Allow for this chat".
- **Nothing is edited or deleted.** There is no tool for it. "Mark done" ticks one open reminder
  matched by title; several matches or none and it asks.
- **Information, not instructions.** Results are bounded (40 items, one line each, 6,000
  characters; a note's first 6,000 characters). Invitation notes are left out of event lists:
  they are written by whoever sent the invitation.

## Permissions (signed Release build)

| What | Key | Source |
|---|---|---|
| Calendar | Info.plist `NSCalendarsFullAccessUsageDescription` (macOS 14+) | developer.apple.com/documentation/bundleresources/information-property-list/nscalendarsfullaccessusagedescription |
| Reminders | Info.plist `NSRemindersFullAccessUsageDescription` (macOS 14+) | developer.apple.com/documentation/bundleresources/information-property-list/nsremindersfullaccessusagedescription |
| Notes | Info.plist `NSAppleEventsUsageDescription` | developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription |
| Calendar and Reminders | entitlement `com.apple.security.personal-information.calendars` | developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.calendars; the hardened runtime's resource list has no separate reminders entitlement (developer.apple.com/documentation/security/hardened-runtime), and developers report Reminders needs the calendars one (developer.apple.com/forums/thread/745752) |
| Notes | entitlement `com.apple.security.automation.apple-events` | developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events |

Debug builds are not hardened, so a missing entitlement only shows in the signed build.

## Testing without anyone's real data

`-TarnFakeLocalApps YES` (Debug only) swaps in made-up stores (`LocalStores.swift`). Unit tests
use them too. `-TarnRealLocalTest YES` with `-TarnScript` (Debug only) uses the real Calendar
and Reminders but writes only into a new "Tarn test" calendar and list, which it deletes at the
end, and logs counts, never event text.

## Hands-on check (each about 15 seconds)

1. Settings → Connectors → Built in: switch Calendar on, click Allow in macOS's dialog. The row
   keeps its plain line, no warning.
2. In a chat: "What's on tomorrow?" The answer lists tomorrow's events as Calendar shows them.
3. "Add dentist next Thursday at 3". The card shows "Dentist", next week's Thursday at 3 pm
   and your default calendar, and has only "Don't allow" and "Allow once". Click Allow once;
   the event appears in Calendar (delete it there afterwards). This is the one write path no
   test has run on a real calendar yet.
4. Switch Notes on, click OK in macOS's dialog, then ask "find my notes about <a word you used>".
   The answer names the right note.

## Small models

Measured with the made-up stores on the 2B, 4B and 9B (thirteen requests each). After the
changes above all three read the calendar, reminders and notes correctly, added the dentist
event, ticked off "pay rent" and asked when a time was vague. The 2B still sometimes claims
it saved something after a refusal, and it saves unrelated facts to memory. All three
connectors on add about 720 tokens to every request (definitions 633, prompt lines 85).
