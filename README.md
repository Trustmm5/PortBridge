[README.md](https://github.com/user-attachments/files/37003131/README.md)
# PortBridge

Transfer files between a Mac and an Android phone over a USB cable. ADB is included, so there is nothing else to install.

**Needs:** macOS 13 or later (Intel or Apple Silicon), an Android phone and a USB data cable.

## Install

1. Download `PortBridge.zip` from [Releases](../../releases).
2. Unzip it and move **PortBridge** to **Applications**.
3. The app is not notarised by Apple, so macOS blocks it the first time. Try to open it, then go to **System Settings → Privacy & Security** and click **Open Anyway**. (On macOS 13 or 14 you can also right-click the app and choose **Open**.)
4. If the app opens but never finds your phone, run this once in Terminal:
   `xattr -dr com.apple.quarantine /Applications/PortBridge.app`

## Set up the phone

1. In **Settings → About phone**, tap **Build number** 7 times.
2. In **Developer options**, turn on **USB debugging**.
3. Connect the cable, unlock the phone and tap **Allow**.

Turn USB debugging off again when you are not using the app.

## Features

Browse, copy both ways, drag and drop, new folder, rename and delete. Deleting is permanent.

## Credits

Created by Ankush: [GitHub](https://github.com/Trustmm5) · [LinkedIn](https://www.linkedin.com/in/ankush-28b0a4360/)

Includes Android Debug Bridge from Google's Android SDK Platform-Tools (Apache License 2.0).
