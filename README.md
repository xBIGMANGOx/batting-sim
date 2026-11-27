# Batting Sim — Phase 1: Camera Test

This app checks whether your iPhone can do the job before you buy anything:
- runs the back camera at 240 fps (or 120/60) and counts the **real** frame rate
- locks a fast shutter and tells you if the garage is **too dark**
- draws a live **body-pose skeleton** to see if it tracks the kids
- shows phone **heat** and a session timer for a 20–30 minute run

Hold or mount the phone **sideways with the USB-C port on the right**. The app only runs that way.

---

## 1. Put the code on GitHub (one time)

1. Sign in at github.com (free account) and click **New repository**.
   - Name: `batting-sim`
   - **Public** is easiest (unlimited free builds). Private also works, with a smaller monthly build allowance.
   - Don't add a README.
2. On the new repo page, click **uploading an existing file**.
3. Unzip `batting-sim-phase1.zip` on your PC, open the `batsim` folder, and drag **everything inside it** into the upload box, including the `.github` folder.
   - If Windows hides `.github`, turn on *View → Show → Hidden items* in File Explorer.
   - After upload you should see `.github/workflows/build.yml`, `BatSim/`, `project.yml` and `README.md` in the repo.
4. Click **Commit changes**.

## 2. Build the app (about 5 minutes)

1. Open the repo's **Actions** tab. If asked, click to enable workflows.
2. A run called **Build iPhone app** starts on its own after each upload. To start one by hand: *Build iPhone app → Run workflow*.
3. When it shows a green check, open the run and download **BatSim-ipa** at the bottom.
4. Unzip it to get **BatSim.ipa**.

If it turns red, open the run, copy the error text from the *Build (unsigned)* step and send it to Claude.

## 3. Install with Sideloadly (Windows)

1. Install **Sideloadly** (sideloadly.io) and **iTunes** from Apple's website (Sideloadly needs its drivers).
2. Plug in the iPhone with a cable and tap **Trust** on the phone.
3. In Sideloadly, drag in **BatSim.ipa**, enter your Apple ID, and click **Start**.
4. On the iPhone:
   - *Settings → Privacy & Security → Developer Mode* → turn on and restart.
   - *Settings → General → VPN & Device Management* → tap your Apple ID → **Trust**.
5. Open **Batting Sim** and allow camera access.

The app stops opening after 7 days. Plug in and click Start in Sideloadly again to renew it.

---

## Phase 1 test (go/no-go)

Set up in the garage: tripod 6–8 ft from the tee on the side opposite the hitter, tee and a few feet of flight in frame, normal garage lights on.

| Check | How | Pass |
|---|---|---|
| Frame rate | Pick 240 fps; watch **Real fps** and the top-right badge | Badge says **GO: 240 fps holding**, real fps 228+ |
| Light | Shutter 1/1000; tap **Re-check light** after changing lights | Light says **Good** (Dim is OK to start) |
| Focus | Tap the tee on screen | Tee looks sharp; Focus says locked |
| Skeleton | Have each kid stand in and take slow swings | Green skeleton stays on them; Pose shows about 25–30 /s |
| Heat | Leave it running 20–30 min | Heat stays Cool/Warm, real fps still holds |

Write down what you see (or screenshot it) and send it back. Those results decide whether we go to Phase 2: ball tracking.
