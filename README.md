# WildFare

An iPhone app for finding Frontier GoWild seats: where you can fly, whether you can get home, and when seats open up.

The app does not search on its own. It talks to a WildFare server, which runs the searches, keeps alerts and sends push notifications. That server is not in this repository. Without one, the app opens but finds nothing.

<p>
<img src="docs/screenshots/home.jpg" width="24%" alt="The Explore tab. A sentence reads From Austin to Anywhere, Mon, Dec 28, one way, for 1 traveler, with each part tappable. Below are a Find GoWild seats button, a map of the US with fares from Austin, and a list of places leaving tomorrow with their lowest fares.">
<img src="docs/screenshots/results.jpg" width="24%" alt="Results for Austin to Anywhere: 81 flights to 43 places, with sort and filter buttons, a strip of days with the lowest fare on each, and a card per city with its lowest GoWild fare.">
<img src="docs/screenshots/flight.jpg" width="24%" alt="A flight from Austin to Orlando with one stop. It shows the times, travel time and stops, the GoWild, Discount Den and Standard fares with seats left, a button to find the trip on flyfrontier.com, and the start of the journey with the stop in Las Vegas.">
<img src="docs/screenshots/planner.jpg" width="24%" alt="Plan a trip, on There and back: 43 places from Austin for two nights away, with day strips for going out and coming home, sort buttons for cheapest or best chance home, and Orlando at the top of the list.">
</p>

## Features

**Search**
- One way, round trip, day trip or red-eye. Up to four airports on each side, airport groups (for example all of South Florida, or groups you make), or Anywhere.
- Flexible dates, traveler count, GoWild-only and max-fare filters. Pick airports from a list, from a map, or nearest to you.
- Results stream in as they are found. Anywhere results group by city, and a map shows a fare pin for each place.
- Route Builder finds self-transfer connections, with each ticket's fare, the layover and a booking link for each.

**Flights**
- Fares and seats left for GoWild, Discount Den and Standard, flight numbers, and every stop and layover (marked overnight when it runs past midnight).
- Way home: how likely GoWild seats are on the way back, flight by flight, with an alert for that day in one tap.
- Seat trend, Add to Calendar, a share card, and a link to book on flyfrontier.com.

**Plan a trip**
- One screen for There and back, Go now, Get me home, City hopping, Meet up and Open-jaw. They share the airport, days and travelers.
- Also: Free days, Wish list, a two-week date grid for one route, Release finder, and ideas for a layover, day trip or stay. The ideas come with the research behind them and a link for every claim.

**Alerts**
- Tap the bell on a results screen to hear when new GoWild seats appear. Long-press it to choose what counts: a fare at or below an amount, few seats left, or a day that just opened.
- Alerts live on the server, tied to this install. Push notifications arrive with the app closed once the server has an Apple push key.

**Everywhere else**
- Home-screen and lock-screen widgets, and a Live Activity for a watched trip or a booked flight on the day.
- Apple Watch app and complications.
- Share a Frontier booking email to the app to add the trip.
- Shortcuts actions, Ask (questions about flights in plain words), trip reports, and a pass tracker that shows whether the pass has paid for itself.
- Peak days are marked in date pickers. The blackout list starts empty, because it depends on which pass you hold.

## Requirements

- Xcode 27.3 or later
- iOS 18 or later, and watchOS 11 for the Watch app
- A WildFare server, with its address and access token

## Build and run

Open `WildFare.xcodeproj` and run the WildFare scheme on a simulator, or:

```sh
xcodebuild -project WildFare.xcodeproj -scheme WildFare -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath build build
```

The simulator needs no signing. For a real phone, put your Apple team ID in `Signing.local.xcconfig` next to `Signing.xcconfig` (git ignores it):

```
DEVELOPMENT_TEAM = ABCDE12345
```

Set the team only there, not in Xcode's Signing pane: Xcode would write it into `project.pbxproj`.

The bundle identifiers start with `dev.wildfare.app`. The app and its extensions share the App Group `group.dev.wildfare.app`, and the app and widget share the Keychain group `dev.wildfare.app.shared`. If you sign with your own team, change these to identifiers your team owns, in the project and in the `.entitlements` files. Live Activity updates with the app closed also need push set up on the server.

## Connect to a server

In the app, open Settings and enter the server's address and access token. The address is stored in the app's settings and the token in the Keychain. Neither is in this code.

- **Simulator:** a server on the same Mac is reached at `http://127.0.0.1:3000`, which is also the default.
- **Phone on the same Wi-Fi:** use the Mac's local address. The app sends the token only over `https` or to a local address.
- **Phone anywhere:** use the server's `https://` address.

## Privacy

There is no account. The server you connect to keeps saved searches, alerts, booked flights and, unless you turn sync off, favorites, recents and the home airport. The pass tracker and other settings stay on the phone.

| What | What is sent | To |
| --- | --- | --- |
| Searches, alerts, planner, Ask, ideas | The airports, dates and question | Your WildFare server |
| Most requests | A random ID made when the app is installed | Your WildFare server |
| Booked flights and share links | Flight numbers, airports and times | Your WildFare server |
| Free days | The free windows found in your calendar (start and end times only) | Your WildFare server |
| AI preferences and feedback | What you typed about yourself, and places you said no to | Your WildFare server |
| Push notifications | A device token for this app | Your WildFare server, then Apple |
| Sky and place weather | An airport's position, rounded to about a kilometer | Open-Meteo |
| Booking | Nothing until you tap; then the route, dates and number of travelers | flyfrontier.com |
| Show on map, in ideas | A place's name and address, when you tap | Apple Maps |

Your location is used only to find the nearest airports, only when you tap for it, and it stays on the phone. The calendar is read only for Free days, and only the free windows are sent, not your events.

## Project layout

```
WildFare/             The app
Shared/               Code shared with the extensions (App Group, Keychain, Live Activity types)
WildFareWidget/       Widgets and Live Activities
WildFareShare/        Share extension for booking emails
WildFareWatch/        Watch app
WatchShared/          Code shared by the phone and the Watch
WildFareWatchWidget/  Watch complications
tools/                Tests, the icon renderer and a scrolling check
design/               Look mockups (open in a browser)
docs/screenshots/     The pictures above
```

## Tests

```sh
swiftc WildFare/BookingEmail.swift tools/booking-tests/main.swift -o /tmp/booking-tests && /tmp/booking-tests
swiftc WatchShared/WatchSnapshot.swift tools/watch-tests/main.swift -o /tmp/watch-tests && /tmp/watch-tests
```

`tools/smoothness.sh <device id>` installs a build that scrolls by itself on a real iPhone and prints how smooth it was. Install the normal app again afterwards.

## Known limitations

- The way-home odds are estimates from the seats the server has seen before, not a promise.
- The pass tracker's regular fares are your own estimates.
- Seat counts change quickly. Check on flyfrontier.com before you go to the airport.
