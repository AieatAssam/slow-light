# App Store Connect setup

Fill in the shared fields here once, then use [app-store/listing.md](app-store/listing.md) for the iPhone version page.

The support and privacy links lead to this folder on `main` of the public GitHub repository `AieatAssam/slow-light`.

## 1. Create the record
**Apps → + → New App**

| Field | Value |
|---|---|
| Platforms | iOS |
| Name | `Slow Light` (nobody has checked that it is free. If it's taken, try `Slow Light Camera`, then `Slow Light: Delay Camera`) |
| Primary language | English (U.K.) |
| Bundle ID | `net.aieat.slowlight` (not registered yet. Register it first under **Certificates, Identifiers & Profiles → Identifiers**. It needs no extra capabilities) |
| SKU | `slowlight` |
| User access | Full |

Do this before adding the secrets in step 7. Uploads fail until the record exists.

## 2. App Information

| Field | Value |
|---|---|
| Subtitle | `Live camera with light delay` |
| Primary category | Photo & Video |
| Secondary category | Entertainment. Education is the other candidate. The app lists seven experiments, but it teaches no course |
| Content rights | No, it does not contain third-party content |
| License agreement | Apple's standard one |

## 3. Age rating

| Question | Answer | Why |
|---|---|---|
| Violence, horror, and every other content question | None | The app shows only the camera view or a drawn room |
| Gambling, simulated gambling, contests, loot boxes | None / No | There are none |
| Messaging, user content, social media, web access, ads | No | The app is offline. A photo or clip goes only where the user saves or shares it |
| Parental controls, age checks | No | There are none |
| Made for Kids | No | Choosing it adds stricter rules, and later updates must keep to them even if you change your mind |

These answers should give **4+**. App Store Connect shows the result before you save.

## 4. App Privacy

| Field | Value |
|---|---|
| Privacy policy URL | `https://github.com/AieatAssam/slow-light/blob/main/store/PRIVACY.md` |
| Do you or your partners collect data? | **No, we do not collect data from this app** |

Then press **Publish**. Using the camera on the device does not count as collecting data, because no picture leaves the iPhone unless the user saves or shares it.

The code and the built app have been checked. The app's own code makes no network calls and links no networking framework, and its privacy manifest (`SlowLight/PrivacyInfo.xcprivacy`) declares no tracking and no collected data. The manifest also gives the reason for the one listed API the app uses, `UserDefaults`, which remembers that the first instructions were seen.

## 5. Pricing and Availability

| Field | Value |
|---|---|
| Price | Free (0.00) |
| Availability | All countries. See the China mainland note below |
| Apple Vision Pro | Untick. The app hasn't been tested on it |
| iPhone and iPad app on Mac | Untick. The app hasn't been tested that way |

**iPhones without LiDAR:** the app can be installed on them and gives them Demo mode. Do not add a required device capability for LiDAR: it would stop those iPhones from installing the app.

**iPad:** the app fills the iPad's screen in every orientation. App Store Connect asks for iPad screenshots (13-inch) before you can submit, and `tools/store_shots.sh` does not take them yet.

**China mainland:** answer **No** to the generative AI and encrypted messaging declarations: the app generates nothing with AI and has no messaging. Some apps are asked for an ICP filing number. If App Store Connect insists on a number you don't have, untick China mainland and release everywhere else.

## 6. Business and compliance
- **Agreements:** accept the free apps agreement under **Business**. Tax and bank details are only for paid apps.
- **EU trader status:** you have to declare it even for a free app. Apple says a hobbyist with no commercial aim may not count as a trader, but the choice is yours to make. Traders must publish an address, phone number and email.
- **Encryption:** already answered inside the builds, so you shouldn't be asked.
- **Accessibility labels:** optional. The app passes Apple's automatic audit and supports VoiceOver, larger text, Reduce Motion and Increase Contrast. Test each on a device before you claim it.

## 7. Signing secrets and TestFlight
The release workflow uses the same secret names as letter-game and cyber-race. Add them under **Settings → Secrets and variables → Actions → Repository secrets**. There are no repository variables to set.

| Secret | What goes in it | Same value as letter-game? |
|---|---|---|
| `APPLE_CERTS_P12` | The Apple Distribution certificate and key, exported as `.p12`, then base64 | Yes |
| `APPLE_CERTS_PASSWORD` | The password of that `.p12` | Yes |
| `APPLE_IOS_PROFILE` | An **App Store** provisioning profile, as base64 | **No.** Make a new one for `net.aieat.slowlight`, with the same certificate |
| `ASC_KEY_P8` | The App Store Connect API key: the whole text of the `.p8` file, not base64 | Yes |
| `ASC_KEY_ID` | That key's ID | Yes |
| `ASC_ISSUER_ID` | The issuer ID shown above the list of keys | Yes |

GitHub never shows a saved secret again, so copy the shared values from your own files, not from letter-game's settings.

The profile can go straight from the file:

```sh
base64 -i Slow_Light_App_Store.mobileprovision | gh secret set APPLE_IOS_PROFILE -R AieatAssam/slow-light
```

Once the secrets are set, a build goes to TestFlight after each push to `main`. Create an internal group, add yourself and install through the TestFlight app. Internal testing doesn't need a public listing.

## 8. Submit
The listing, the privacy policy, the support page and the review notes were checked against the app in the simulator, in Demo mode. Nobody has checked them against the live camera view. The simulator has no silent switch either, so nobody has checked that silent mode silences the timer, or that the timer can be heard from 4 metres. Check 34 in [docs/DEVICE-CHECKS.md](../docs/DEVICE-CHECKS.md) covers both. Before you submit, use the TestFlight build on a LiDAR iPhone and read them once more beside it.

On the version page, fill in the listing, pick a build and press **Add for Review**. **The version number must match the build**: App Store Connect starts at 1.0, but builds are numbered by date, such as 2026.12.31.

## Taking the pictures
Run `tools/store_shots.sh` on a Mac, and again after visual changes. It runs the UI test class `StoreShots` in a new simulator for each size and saves every picture at Apple's exact size. To retake only some, name them: `tools/store_shots.sh store/app-store 06-speed:iphone-6.9`. The pictures in the `screenshots` folder are from the last run. App Store Connect accepts at most ten screenshots per size, as JPEG or PNG without transparency.

The simulator has no camera, so these pictures all show Demo mode.

**Add camera pictures yourself.** App Review expects screenshots of the app in use, and the main use is the live camera. Pictures of only a drawn room could be sent back.

1. Install the TestFlight build on a LiDAR iPhone. An iPhone 16 Pro or later takes screenshots at the 6.3-inch size, and an iPhone 16 Pro Max or later at the 6.9-inch size.
2. Prop up the iPhone and have someone wave from 4 metres away.
3. Take screenshots of the wave, the pulse, split colours on waving arms and the delay map. Get the agreement of anyone who can be recognised.
4. Put the camera pictures first in App Store Connect, and the Demo mode pictures after them.
