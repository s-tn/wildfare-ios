# WildFare

A SwiftUI app for finding Frontier GoWild seats, with home-screen and lock-screen widgets, a Live Activity, a share extension, an Apple Watch app and Shortcuts actions.

The app does not search on its own. It talks to a WildFare server, which does the searching, keeps alerts and sends push notifications. That server is not part of this repository. Without one, the app opens but finds nothing.

```
WildFare/             The app
Shared/               Code the app shares with its widget (App Group, Keychain)
WildFareWidget/       Widgets and the Live Activity
WildFareShare/        Share extension (booking emails)
WildFareWatch/        Watch app, with WatchShared/
WildFareWatchWidget/  Watch complications
tools/                Small test programs, the icon renderer and a scrolling check
design/               Look mockups (open in a browser)
```

## Build

Open `WildFare.xcodeproj` in Xcode and run the WildFare scheme on a simulator, or:

```sh
xcodebuild -project WildFare.xcodeproj -scheme WildFare -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath build build
```

For a real phone, put your Apple team ID in `Signing.local.xcconfig` next to `Signing.xcconfig` (git ignores it):

```
DEVELOPMENT_TEAM = ABCDE12345
```

The bundle identifiers start with `dev.wildfare.app`, and the app and widget share the App Group `group.dev.wildfare.app` and the Keychain group `dev.wildfare.app.shared`. Set the team only there, not in Xcode's Signing pane: Xcode would write it into `project.pbxproj`. If you sign with your own team, change these to identifiers your team owns, in the project and in the `.entitlements` files.

## Connect to a server

Under Settings in the app, enter the server's address and its access token. The address is kept in the app's settings and the token in the Keychain. Neither is in this code.

## Tests

```sh
swiftc WildFare/BookingEmail.swift tools/booking-tests/main.swift -o /tmp/booking-tests && /tmp/booking-tests
swiftc WatchShared/WatchSnapshot.swift tools/watch-tests/main.swift -o /tmp/watch-tests && /tmp/watch-tests
```

## What the app does

- One-way, round-trip, day-trip and red-eye search, with up to four airports per side or Anywhere on either end
- Route Builder for self-transfer connections, with each ticket's fare, the layover, and a booking link per ticket
- Flexible dates (up to three extra days per direction), traveler count, GoWild-only and max-fare filters
- Results stream in live; Anywhere searches group by city with the lowest fare
- Sort by cheapest, earliest or fastest; nonstop-only filter; pull to refresh
- Flight detail with fare, seats, flight numbers, a link out to Frontier and sharing
- Stops spelled out: where a flight stops, how long each layover is (marked overnight when it runs past midnight), and flying time against time at stops. Settings → Result details chooses which of these each list row shows, with a live example; a flight's own screen always shows all of it
- Way home: from "If you wait" in Get me home, or a flight's detail ("Will there be a flight home?"), see how likely GoWild seats are on the way back, flight by flight, and set an alert for that day
- Favorites and recent searches, synced through the server
- Alerts: tap the bell on a results screen to be notified when new GoWild seats appear for that search, or long-press it to choose triggers (fare at or below, seats running low, just opened); the Saved tab lists what is being watched and what has fired
- Plan a trip: one screen for There and back (where can I go and still get home), Go now, Get me home, City hopping, Meet up and Open-jaw, sharing the airport, days and travelers. Beside it: Free days, Wish list, Date grid (two weeks of one route), Release finder and Things to do
- Airport groups (for example all of South Florida), including groups you make yourself, and a map of Anywhere results with fare pins
- Seat trend on a flight's detail, "Alert me about the way home" to set a return alert in one tap, Add to Calendar, and a share card
- AI ideas for a layover, a day trip or a stay, with the research shown as it happens and a link for every claim
- Pass value: log the trips you took and what the regular fare would have been, and see whether the pass has paid for itself (kept on the device; the regular fare is your own estimate, because searches only report the GoWild fare)
- Home-screen and lock-screen widgets, a Live Activity for a watched trip, and Shortcuts actions
- Peak days are marked in the date picker. The blackout list is empty until you fill it in, because it depends on which pass you hold
