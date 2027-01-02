# Privacy Policy

**Hausmeister** · Last updated: January 2, 2027

The app shows its privacy policy under Settings → About, in English, German or French.

## In short

Hausmeister doesn’t collect any data about you. There’s no account with the developer, no analytics, no advertising and
no tracking. The app only talks to your own Home Assistant server and to the few services listed below.

## Your Home Assistant server

The address, credentials and all content such as dashboards, devices, states and history travel directly between your
device and your server. The developer receives none of it. What your server stores is up to your Home Assistant
installation.

Live pictures from cameras and, when you turn on the microphone there, your voice also go through your server or directly to
the camera. To find the way there, the app may use the STUN and TURN servers set in Home Assistant, which see your IP
address; a TURN server relays the encrypted connection.

What you write or say to Assist goes to your server; whether it uses cloud services for that depends on the assistant set
up there. The app only records while it is listening and keeps no recording.

## On your device

Credentials are stored encrypted in the iOS keychain, as are a client certificate and HTTP headers for an access proxy. The
certificate and headers only go to the addresses of the home you entered them for. The server address, settings and a copy of the dashboard
configuration for starting without a connection are kept in the app’s storage. Device states aren’t stored.

For widgets and Shortcuts, the app shares the server address, credentials and the names and icons of your entities with
its widget extension on the same device. For Spotlight, it stores the names of entities and dashboards in the device’s
search index; this can be turned off in the settings.

If motion should wake the kiosk screen, the app compares pictures from the front camera on the device; they are neither
stored nor sent.

Signing out deletes the credentials; deleting the app removes everything. Data you chose to sync is covered under
[iCloud](#icloud).

## iCloud

Syncing through iCloud is off until you turn it on in the settings, separately for settings, sign-in and SSH data.

Access token, client certificate, HTTP headers, SSH password, private key, passphrase, server addresses, host keys, your favourites and details about your
dashboards are then stored in iCloud Keychain. It is end-to-end encrypted; neither Apple nor the developer can read it. Appearance and
sorting are stored in the app’s iCloud storage.

This data stays in iCloud when you sign out on one device only or delete the app, until you delete it in the settings
under iCloud.

## Apple Watch

The Apple Watch app receives the server address, a copy of the credentials (including a client certificate and HTTP headers), your watch favourites and the names and icons
of your entities from the iPhone app over the encrypted connection between iPhone and watch. It stores the credentials in
the watch’s keychain and then talks to your server directly. Signing out on the iPhone also deletes the data on the
watch. This applies to every home you’re signed in to.

## Home Assistant App

Like the official app, Hausmeister registers itself as a device in your Home Assistant (can be turned off). The app then
sends device sensors such as battery, storage, connection type and Wi-Fi name, and if you choose, location, activity and
steps, only to your own server, where they are stored like any Home Assistant integration’s data. If you’re signed in to
several homes, each of them receives this data.

If you add Hausmeister’s filter to a Focus in iOS, the app also sends whether that Focus is on and the name you gave it there.
If a zone has an iBeacon, the app uses your location permission to notice it and tells the home the zone belongs to. When you
scan an NFC tag, its ID goes to your server.

## Push server

Notifications and Live Activities while the app is closed go through a push server you run yourself and Apple Push
Notification service. The push server receives the content of notifications and Live Activities and your device’s push
tokens. Without a push server set up, none of this is sent.

## SSH shell

When you use the shell, the app connects over SSH directly to the server you enter. Password, private key and passphrase
are stored encrypted in this device’s iOS keychain and are not shared with extensions or the watch. The private key only
leaves the device if you save the SSH data to iCloud (see [iCloud](#icloud)). Address, user name and the host keys you
confirmed are kept in the app’s settings. Signing out deletes password and key.

## Version check

To show whether your Home Assistant version is up to date, the app fetches the public file
`version.home-assistant.io/stable.json` without signing in, if your server doesn’t provide this itself. As with any
website visit, its operator sees your IP address. No data about you or your server is sent.

## Content from other providers

Map views use Apple Maps. Picture, web page and custom cards load content from the addresses set in your dashboard. These
providers see your IP address, and their privacy policies apply.

## Permissions

The app asks for local network access to find your server during setup and reach it at home, and for Face ID for the app
lock. For the Home Assistant app it asks for notifications and, only when you turn it on, for location and motion &
fitness. It uses NFC only while you scan or write a tag. It asks for the microphone when you want to talk to Assist or
through a camera, and for the camera when motion should wake the kiosk screen. iOS only reveals the Wi-Fi name with
location access.

## Contact

You can ask privacy questions as an [issue in the GitHub repository](https://github.com/Lmntrixpy/Hausmeister/issues).
Changes to this policy are published there too.
