// swift -module-cache-path /private/tmp/StringMateAppleCache Apple/verify.swift
// Run from project root with Apple command-line tools. Checks project wiring
// and shipped resources independently from Xcode, actool and signing.
import Foundation

let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
func bytes(_ name:String) throws -> Data {
    try Data(contentsOf:root.appendingPathComponent(name))
}
func dictionary(_ name:String) throws -> [String:Any] {
    let input = try bytes(name)
    return try PropertyListSerialization.propertyList(from:input,format:nil) as! [String:Any]
}
func exists(_ name:String) -> Bool { FileManager.default.fileExists(atPath:root.appendingPathComponent(name).path) }
let project = try dictionary("StringMate.xcodeproj/project.pbxproj")
let objects = project["objects"] as! [String:[String:Any]]
let first = objects[project["rootObject"] as! String]!
precondition(first["isa"] as? String == "PBXProject")
let targetID = (first["targets"] as! [String]).first!
let target = objects[targetID]!
let sync = objects[(target["fileSystemSynchronizedGroups"] as! [String]).first!]!
precondition(sync["path"] as? String == "Sources")
let scheme = try String(decoding:bytes("StringMate.xcodeproj/xcshareddata/xcschemes/StringMate.xcscheme"),as:UTF8.self)
precondition(scheme.contains("BlueprintIdentifier=\"\(targetID)\""))
for item in objects.values {
    for field in ["children","buildConfigurations","buildPhases","files","targets","fileSystemSynchronizedGroups"] {
        for ref in item[field] as? [String] ?? [] { precondition(objects[ref] != nil,ref) }
    }
    for field in ["fileRef","productReference","mainGroup","buildConfigurationList","productRefGroup"] {
        if let ref = item[field] as? String { precondition(objects[ref] != nil,ref) }
    }
}
let list = objects[target["buildConfigurationList"] as! String]!
for id in list["buildConfigurations"] as! [String] {
    // Xcode serializes some values (including runpath search paths) as arrays.
    let values = objects[id]!["buildSettings"] as! [String:Any]
    let settings = values.compactMapValues { $0 as? String }
    let baseConfig = objects[id]!["baseConfigurationReference"] as! String
    precondition(objects[baseConfig]?["path"] as? String == "Build.xcconfig" && exists("Apple/Build.xcconfig"))
    precondition(settings["INFOPLIST_FILE"] == "Apple/Info.plist")
    precondition(settings["CODE_SIGN_ENTITLEMENTS[sdk=macosx*]"] == "Apple/Mac.entitlements")
    precondition(settings["SUPPORTED_PLATFORMS"] == "iphoneos iphonesimulator macosx")
    precondition(settings["IPHONEOS_DEPLOYMENT_TARGET"] == "17.0" && settings["MACOSX_DEPLOYMENT_TARGET"] == "14.0")
}
let phases = (target["buildPhases"] as! [String]).map{ objects[$0]! }
let resources = phases.first { $0["isa"] as? String == "PBXResourcesBuildPhase" }!
let paths = (resources["files"] as! [String]).map { objects[objects[$0]!["fileRef"] as! String]!["path"] as! String }
precondition(Set(paths) == ["Assets","Brand.xcassets"])
for file in ["catalog.sqlite","Logo.png","Parser/ReadGuitarPro.js","Parser/alphaTab.js","Sounds/sonivox.sf2"] {
    precondition(exists("Assets/"+file),file)
}
let count = try FileManager.default.contentsOfDirectory(atPath:"Assets/Audio").filter{$0.hasSuffix(".m4a")}.count
precondition(count == 19)
let info = try dictionary("Apple/Info.plist")
let entitlements = try dictionary("Apple/Mac.entitlements")
precondition(entitlements["com.apple.security.device.audio-input"] as? Bool == true)
precondition(info["NSMicrophoneUsageDescription"] != nil)
precondition(info["UIBackgroundModes"] as? [String] == ["audio"])
let documents = info["CFBundleDocumentTypes"] as! [[String:Any]]
let raw = try String(decoding:bytes("Sources/ImportScore.swift"),as:UTF8.self)
let line = raw.components(separatedBy:"static let extensions = ")[1].components(separatedBy:"\n")[0]
let supported = try JSONDecoder().decode([String].self,from:Data(line.utf8))
let advertised = documents.flatMap{$0["CFBundleTypeExtensions"] as! [String]}
precondition(advertised.count == 8 && Set(advertised) == Set(supported))
precondition(documents.allSatisfy{$0["CFBundleTypeRole"] as? String == "Viewer"})
let path = "Apple/Brand.xcassets/AppIcon.appiconset/"
let catalogue = try JSONSerialization.jsonObject(with:bytes(path+"Contents.json")) as! [String:Any]
let icons = catalogue["images"] as! [[String:String]]
precondition(icons.count == 11)
for item in icons {
    let data = try bytes(path+item["filename"]!)
    let expected = Int(item["size"]!.split(separator:"x")[0])! * (item["scale"] == "2x" ? 2 : 1)
    precondition(data.prefix(4) == Data([137,80,78,71]))
    for start in [16,20] {
        let length = data[start..<start+4].reduce(0){ $0 * 256 + Int($1) }
        precondition(expected == length)
    }
    if item["platform"] == "ios" { precondition(data[25] == 2) }
}
let icon = try bytes("Apple/StringMate.icns")
precondition(icon.prefix(4) == Data("icns".utf8))
print("Project wiring OK ·",objects.count,"objects ·",count,"recordings ·",icons.count,"icons ·",advertised.count,"file types")
