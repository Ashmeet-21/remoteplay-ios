# Steam streaming: set up Sunshine on your own PC

The Steam tab streams from a PC you own that runs [Sunshine](https://github.com/LizardByte/Sunshine)
(free, open source). No paid cloud. This first version works on the **home network only**.

## 1. Install Sunshine (Windows)
1. Download the latest Windows installer from Sunshine's GitHub releases page.
2. Install it. Allow it through Windows Firewall for **Private** networks only (not Public).
3. Open `https://localhost:47990` on the PC. The browser warns about the certificate: that is Sunshine's own
   self-signed one, so continue. Create a username and password; this is Sunshine's admin login.
4. Under **Applications**, check that **Steam Big Picture** is in the list (Sunshine adds it when Steam is installed).

Recommended for an RTX 3050 laptop: in **Configuration → Video**, leave the encoder on NVENC (auto).
Plug the laptop in while streaming.

## 2. Pair the iPad (same Wi-Fi)
1. On the iPad: **Steam** tab → enter the PC's local IP (on the PC: `ipconfig`, "IPv4 Address", e.g. `192.168.1.20`) → **Add**.
2. Tap **Pair with this PC**. The iPad shows a 4-digit PIN.
3. On the PC, in Sunshine's web page → **PIN**, type the PIN and a name for the device.
4. The iPad lists the PC's apps. Tap **Steam Big Picture**.

## Security rules
- **Never** forward Sunshine's ports (47984–48010) or its web page (47990) on your router.
- Pair only on your own home network. The admin password stays on the PC; the app never asks for it.
- The iPad's pairing certificate lives in its Keychain. To revoke it: Sunshine web page → **Clients** → remove it.
- Playing from outside the home (e.g. from India) needs a private VPN such as Tailscale. That is a later step,
  and still with no ports opened.

## What the overlay shows (triple tap to hide)
- **fps · Mbps**: frames shown per second, video bitrate received
- **RTT ± variance**: round trip to the PC, measured by the stream itself
- **dropped**: frames the iPad could not show (a keyframe is requested each time)
- **host**: Sunshine's capture + encode time · **net**: time to receive one frame · **queue**: waiting before decode
- **submit**: time to hand a frame to the iPad's hardware decoder. The decoder's own time is not visible
  through Apple's display layer, so it is not shown separately.
