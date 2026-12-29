Pixel 2000s desktop PC favicon set: a well-loved beige PC running Windows XP
(hand-pixelled at 16x16 and 32x32: CRT monitor + tower case, the XP desktop
on the screen: blue sky, green hill, taskbar with the green Start button;
the 32x32 one adds clouds, a keyboard and a mug of coffee)

These files live in assets/favicons. index.html links them from <head>:

<link rel="icon" href="assets/favicons/favicon.ico" sizes="48x48">
<link rel="icon" href="assets/favicons/favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="assets/favicons/apple-touch-icon.png">
<link rel="manifest" href="assets/favicons/site.webmanifest">

Files
- favicon.ico          16/32/48 px, for all browsers
- favicon.svg          vector, stays pixel-crisp at any size
- favicon-16x16.png, favicon-32x32.png   plain PNG fallbacks
- apple-touch-icon.png 180x180, the PC on a wooden desk in a dusk-blue room (iOS home screen)
- icon-192.png, icon-512.png   the same, for the web manifest / Android
- site.webmanifest     fill in your site name

favicon.py draws all of them: change a sprite there and run python3 _tools/favicon.py
