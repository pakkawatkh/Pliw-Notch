import Foundation

/// Bilingual localization (Thai & English) for Pliw Notch.
public enum L10n {
    public static func t(_ key: Key, lang: AppLanguage) -> String {
        switch lang {
        case .th: return key.th
        case .en: return key.en
        }
    }

    public enum Key {
        case appName
        case toolExpressFinder
        case toolShelf
        case pinPanel
        case unpinPanel
        case snapToNotch
        case closePanel
        case settings
        case dragHeaderHint

        // Finder
        case recents
        case photos
        case desktop
        case downloads
        case documents
        case home
        case pinnedFolders
        case pinCurrentFolder
        case unpinFolder
        case searchPlaceholder
        case emptyFolder
        case dropToCopyHint
        case photosDropHint
        case photosPermissionTitle
        case photosPermissionDesc
        case photosAllowAccess
        case photosEmpty
        case openInPhotos
        case photosAll
        case photosFavorites
        case photosScreenshots
        case photosVideos
        case photosSelfies
        case photosAlbums

        // AirDrop
        case airDrop
        case airDropEmptyTitle
        case airDropEmptySubtitle
        case airDropDropHint
        case airDropSendNow
        case airDropSendWithCount
        case airDropClearQueue
        case airDropContextAction
        case sortByDate
        case sortByName
        case sortByKind
        case gridView
        case listView
        case showHiddenFiles
        case openItem
        case revealInFinder
        case copyFile
        case copyPath
        case moveToTrash
        case moveToTrashConfirmDesc
        case cancel
        case selectedCount
        case itemsCount

        // Shelf
        case shelfEmptyTitle
        case shelfEmptySubtitle
        case shelfDropHere
        case shelfClearAll
        case shelfRemove
        case shelfCopyText
        case shelfOpenLink

        // Menu Bar Status Item
        case toggleNotchPanel
        case checkForUpdates
        case launchAtLogin
        case quit

        // Settings
        case settingsTitle
        case languageLabel
        case hoverGlowLabel
        case externalDisplaysLabel
        case autoHideLabel
        case defaultViewLabel
        case convertHEICLabel
        case dropCornerLabel
        case dropCornerBottomRight
        case dropCornerBottomLeft
        case generalSection
        case finderSection
        case versionLabel

        // Updater
        case updateAvailable
        case updateNow
        case updating
        case later
        case upToDate
        case updateCheckFailed

        var th: String {
            switch self {
            case .appName: return "Pliw Notch"
            case .toolExpressFinder: return "Finder"
            case .toolShelf: return "ถาดพักของ"
            case .pinPanel: return "ปักหมุดหน้าต่างค้างไว้"
            case .unpinPanel: return "ยกเลิกการปักหมุด"
            case .snapToNotch: return "ดูดกลับเข้าติ่ง"
            case .closePanel: return "ปิดแผง"
            case .settings: return "ตั้งค่า"
            case .dragHeaderHint: return "ลากแถบด้านบนเพื่อย้ายหน้าต่างลอย"

            case .recents: return "ล่าสุด"
            case .photos: return "รูปภาพ"
            case .desktop: return "เดสก์ท็อป"
            case .downloads: return "ดาวน์โหลด"
            case .documents: return "เอกสาร"
            case .home: return "หน้าหลัก"
            case .pinnedFolders: return "โฟลเดอร์ที่ปักหมุด"
            case .pinCurrentFolder: return "ปักหมุดโฟลเดอร์นี้"
            case .unpinFolder: return "เลิกปักหมุด"
            case .searchPlaceholder: return "ค้นหาไฟล์ในโฟลเดอร์นี้..."
            case .emptyFolder: return "ไม่มีไฟล์ในโฟลเดอร์นี้"
            case .dropToCopyHint: return "วางไฟล์เพื่อคัดลอกเข้าโฟลเดอร์นี้"
            case .photosDropHint: return "วางรูปภาพหรือวิดีโอเพื่อบันทึกลงคลัง Photos"
            case .photosPermissionTitle: return "เปิดสิทธิ์เข้าถึงคลัง Photos"
            case .photosPermissionDesc: return "อนุญาตให้ Pliw Notch แสดงรูปภาพของคุณ เพื่อลากรูปออกและวางรูปเพิ่มเข้าคลังได้ทันที"
            case .photosAllowAccess: return "อนุญาตเข้าถึง Photos"
            case .photosEmpty: return "ยังไม่มีรูปภาพในคลัง Photos"
            case .openInPhotos: return "เปิดแอป Photos"
            case .photosAll: return "ทั้งหมด"
            case .photosFavorites: return "รายการโปรด"
            case .photosScreenshots: return "ภาพหน้าจอ"
            case .photosVideos: return "วิดีโอ"
            case .photosSelfies: return "เซลฟี่"
            case .photosAlbums: return "อัลบั้ม"

            case .airDrop: return "AirDrop"
            case .airDropEmptyTitle: return "ลากไฟล์หรือรูปภาพมาวางเพื่อเตรียมส่ง AirDrop"
            case .airDropEmptySubtitle: return "วางได้หลายไฟล์พร้อมกัน แล้วกดปุ่มส่งด้านล่างทีเดียวได้เลย"
            case .airDropDropHint: return "ปล่อยเพื่อเพิ่มเข้าคิว AirDrop"
            case .airDropSendNow: return "ส่งด้วย AirDrop"
            case .airDropSendWithCount: return "ส่งด้วย AirDrop"
            case .airDropClearQueue: return "ล้างคิว"
            case .airDropContextAction: return "ส่งด้วย AirDrop"
            case .sortByDate: return "แก้ไขล่าสุด"
            case .sortByName: return "ชื่อ"
            case .sortByKind: return "ประเภท"
            case .gridView: return "มุมมองตาราง"
            case .listView: return "มุมมองรายการ"
            case .showHiddenFiles: return "แสดงไฟล์ที่ซ่อน"
            case .openItem: return "เปิด"
            case .revealInFinder: return "แสดงใน Finder"
            case .copyFile: return "คัดลอกไฟล์"
            case .copyPath: return "คัดลอกพาธ"
            case .moveToTrash: return "ย้ายไปที่ถังขยะ"
            case .moveToTrashConfirmDesc: return "คุณสามารถกู้คืนรายการเหล่านี้จากถังขยะได้ภายหลัง"
            case .cancel: return "ยกเลิก"
            case .selectedCount: return "ที่เลือก"
            case .itemsCount: return "รายการ"

            case .shelfEmptyTitle: return "ลากไฟล์ รูป ลิงก์ หรือข้อความ มาวางที่ติ่งได้เลย"
            case .shelfEmptySubtitle: return "ของที่วางไว้จะพักอยู่ที่นี่ พร้อมให้ลากไปวางในแอปอื่นได้ทันที"
            case .shelfDropHere: return "ปล่อยเพื่อเก็บลงถาดพักของ"
            case .shelfClearAll: return "ล้างทั้งหมด"
            case .shelfRemove: return "นำออก"
            case .shelfCopyText: return "คัดลอก"
            case .shelfOpenLink: return "เปิดลิงก์"

            case .toggleNotchPanel: return "เปิด/ปิดแผง Pliw Notch"
            case .checkForUpdates: return "ตรวจสอบอัปเดต..."
            case .launchAtLogin: return "เปิดอัตโนมัติเมื่อเข้าสู่ระบบ"
            case .quit: return "ออกจาก Pliw Notch"

            case .settingsTitle: return "ตั้งค่า Pliw Notch"
            case .languageLabel: return "ภาษา / Language"
            case .hoverGlowLabel: return "แสดงแสงเรืองเบาๆ เมื่อเมาส์เข้าติ่ง"
            case .externalDisplaysLabel: return "เปิดใช้งานบนจอนอก (ขอบกลางบน)"
            case .autoHideLabel: return "พับเก็บอัตโนมัติเมื่อคลิกด้านนอก (โหมดติดติ่ง)"
            case .defaultViewLabel: return "มุมมอง Finder เริ่มต้น"
            case .convertHEICLabel: return "แปลงรูป HEIC เป็น JPG อัตโนมัติเมื่อลากออก (รองรับ LINE)"
            case .dropCornerLabel: return "ตำแหน่งเป้าวางไฟล์ด้านล่าง"
            case .dropCornerBottomRight: return "มุมขวาล่าง"
            case .dropCornerBottomLeft: return "มุมซ้ายล่าง"
            case .generalSection: return "ทั่วไป"
            case .finderSection: return "Finder"
            case .versionLabel: return "เวอร์ชัน"

            case .updateAvailable: return "มีเวอร์ชันใหม่พร้อมอัปเดต"
            case .updateNow: return "อัปเดตทันที"
            case .updating: return "กำลังอัปเดต..."
            case .later: return "ไว้ทีหลัง"
            case .upToDate: return "Pliw Notch เป็นเวอร์ชันล่าสุดแล้ว"
            case .updateCheckFailed: return "ไม่สามารถตรวจสอบอัปเดตได้"
            }
        }

        var en: String {
            switch self {
            case .appName: return "Pliw Notch"
            case .toolExpressFinder: return "Finder"
            case .toolShelf: return "Drop Shelf"
            case .pinPanel: return "Pin Panel"
            case .unpinPanel: return "Unpin Panel"
            case .snapToNotch: return "Snap to Notch"
            case .closePanel: return "Close"
            case .settings: return "Settings"
            case .dragHeaderHint: return "Drag header to float anywhere"

            case .recents: return "Recents"
            case .photos: return "Photos"
            case .desktop: return "Desktop"
            case .downloads: return "Downloads"
            case .documents: return "Documents"
            case .home: return "Home"
            case .pinnedFolders: return "Pinned"
            case .pinCurrentFolder: return "Pin This Folder"
            case .unpinFolder: return "Unpin"
            case .searchPlaceholder: return "Filter files..."
            case .emptyFolder: return "This folder is empty"
            case .dropToCopyHint: return "Drop files to copy into this folder"
            case .photosDropHint: return "Drop photos or videos to save to Photos"
            case .photosPermissionTitle: return "Enable Photos Library Access"
            case .photosPermissionDesc: return "Allow Pliw Notch to browse your Photos library so you can drag photos out and drop new ones in."
            case .photosAllowAccess: return "Allow Photos Access"
            case .photosEmpty: return "No photos found in your library"
            case .openInPhotos: return "Open Photos App"
            case .photosAll: return "All"
            case .photosFavorites: return "Favorites"
            case .photosScreenshots: return "Screenshots"
            case .photosVideos: return "Videos"
            case .photosSelfies: return "Selfies"
            case .photosAlbums: return "Albums"

            case .airDrop: return "AirDrop"
            case .airDropEmptyTitle: return "Drag files or images here to stage for AirDrop"
            case .airDropEmptySubtitle: return "Queue multiple items, then send them all in one click"
            case .airDropDropHint: return "Release to add to AirDrop queue"
            case .airDropSendNow: return "Send via AirDrop"
            case .airDropSendWithCount: return "Send via AirDrop"
            case .airDropClearQueue: return "Clear Queue"
            case .airDropContextAction: return "Share via AirDrop"
            case .sortByDate: return "Date Modified"
            case .sortByName: return "Name"
            case .sortByKind: return "Kind"
            case .gridView: return "Grid View"
            case .listView: return "List View"
            case .showHiddenFiles: return "Show Hidden Files"
            case .openItem: return "Open"
            case .revealInFinder: return "Reveal in Finder"
            case .copyFile: return "Copy File"
            case .copyPath: return "Copy Path"
            case .moveToTrash: return "Move to Trash"
            case .moveToTrashConfirmDesc: return "You can restore these items from the Trash later."
            case .cancel: return "Cancel"
            case .selectedCount: return "selected"
            case .itemsCount: return "items"

            case .shelfEmptyTitle: return "Drag files, images, links, or text onto the notch"
            case .shelfEmptySubtitle: return "Dropped items stay here ready to drag into any other app"
            case .shelfDropHere: return "Release to save in Drop Shelf"
            case .shelfClearAll: return "Clear All"
            case .shelfRemove: return "Remove"
            case .shelfCopyText: return "Copy"
            case .shelfOpenLink: return "Open Link"

            case .toggleNotchPanel: return "Toggle Pliw Notch Panel"
            case .checkForUpdates: return "Check for Updates..."
            case .launchAtLogin: return "Launch at Login"
            case .quit: return "Quit Pliw Notch"

            case .settingsTitle: return "Pliw Notch Settings"
            case .languageLabel: return "Language / ภาษา"
            case .hoverGlowLabel: return "Subtle glow when cursor enters notch"
            case .externalDisplaysLabel: return "Enable on external / non-notch displays"
            case .autoHideLabel: return "Auto-hide on outside click (docked mode)"
            case .defaultViewLabel: return "Default Finder view"
            case .convertHEICLabel: return "Auto-convert HEIC to JPG on drag (LINE & web compatible)"
            case .dropCornerLabel: return "Bottom drop capsule corner"
            case .dropCornerBottomRight: return "Bottom Right"
            case .dropCornerBottomLeft: return "Bottom Left"
            case .generalSection: return "General"
            case .finderSection: return "Finder"
            case .versionLabel: return "Version"

            case .updateAvailable: return "New version available"
            case .updateNow: return "Update Now"
            case .updating: return "Updating..."
            case .later: return "Later"
            case .upToDate: return "Pliw Notch is up to date"
            case .updateCheckFailed: return "Could not check for updates"
            }
        }
    }
}
