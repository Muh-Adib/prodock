import Foundation

public struct DiskInfoRecord: Equatable, Sendable {
    public let deviceIdentifier: String
    public let volumeName: String
    public let volumeUUID: String
    public let partitionUUID: String?
    public let mountPoint: String
    public let filesystem: String
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let isExternal: Bool
    public let isInternal: Bool
    public let isDiskImage: Bool
}

public struct AttachedImageEntity: Equatable, Sendable {
    public let devEntry: String
    public let contentHint: String
    public let mountPoint: String
}

public struct AttachedImageRecord: Equatable, Sendable {
    public let imagePath: String
    public let entities: [AttachedImageEntity]

    public var wholeDiskEntry: String? {
        entities.first?.devEntry
    }

    public var apfsVolumeEntry: String? {
        entities.first(where: { $0.contentHint == DiskInspector.apfsHint })?.devEntry
    }
}

public final class DiskInspector: @unchecked Sendable {
    public static let apfsHint = "41504653-0000-11AA-AA11-00306543ECAC"
    private let shell: ShellRunning
    private let cacheLock = NSLock()
    private var infoCache: [String: (record: DiskInfoRecord, fetchedAt: Date)] = [:]
    private let cacheTTL: TimeInterval = 30.0

    public init(shell: ShellRunning = ShellRunner.shared) {
        self.shell = shell
    }

    public func invalidateCache() {
        cacheLock.lock()
        infoCache.removeAll()
        cacheLock.unlock()
    }

    public func discoverExternalDrives() -> [PhysicalDriveCandidate] {
        let listRes = shell.run(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist", "external"], timeout: 10.0)
        guard listRes.exitCode == 0,
              let data = listRes.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return []
        }

        var devIDs: [String] = []
        if let disksAndPartitions = plist["AllDisksAndPartitions"] as? [[String: Any]] {
            for disk in disksAndPartitions {
                if let partitions = disk["Partitions"] as? [[String: Any]] {
                    for part in partitions {
                        if let id = part["DeviceIdentifier"] as? String {
                            devIDs.append(id)
                        }
                    }
                }
                if let volumes = disk["APFSVolumes"] as? [[String: Any]] {
                    for vol in volumes {
                        if let id = vol["DeviceIdentifier"] as? String {
                            devIDs.append(id)
                        }
                    }
                }
            }
        } else if let allDisks = plist["AllDisks"] as? [String] {
            devIDs = allDisks
        }

        var candidates: [PhysicalDriveCandidate] = []
        var seenUUIDs = Set<String>()

        for dev in devIDs {
            guard let info = diskInfo(for: dev),
                  !info.volumeUUID.isEmpty,
                  !info.mountPoint.isEmpty,
                  !info.isDiskImage,
                  !seenUUIDs.contains(info.volumeUUID) else {
                continue
            }
            seenUUIDs.insert(info.volumeUUID)
            let bundles = findBackingImages(at: info.mountPoint)
            let space = fileSystemSpace(at: info.mountPoint)
            candidates.append(
                PhysicalDriveCandidate(
                    name: info.volumeName.isEmpty ? URL(fileURLWithPath: info.mountPoint).lastPathComponent : info.volumeName,
                    volumeUUID: info.volumeUUID,
                    partitionUUID: info.partitionUUID,
                    mountPoint: info.mountPoint,
                    deviceIdentifier: "/dev/\(info.deviceIdentifier)",
                    filesystem: info.filesystem,
                    totalBytes: space?.totalBytes ?? info.totalBytes,
                    freeBytes: space?.freeBytes ?? info.freeBytes,
                    detectedBackingImages: bundles
                )
            )
        }

        return candidates.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func diskInfo(for identifierOrUUIDOrPath: String, useCache: Bool = true) -> DiskInfoRecord? {
        if useCache {
            cacheLock.lock()
            if let entry = infoCache[identifierOrUUIDOrPath],
               Date().timeIntervalSince(entry.fetchedAt) < cacheTTL {
                cacheLock.unlock()
                return entry.record
            }
            cacheLock.unlock()
        }

        let res = shell.run(
            executable: "/usr/sbin/diskutil",
            arguments: ["info", "-plist", identifierOrUUIDOrPath],
            timeout: 8.0
        )
        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }

        let devId = (dict["DeviceIdentifier"] as? String) ?? ""
        let volName = (dict["VolumeName"] as? String) ?? ""
        let volUUID = (dict["VolumeUUID"] as? String) ?? ""
        let partUUID = dict["DiskUUID"] as? String
        let mp = (dict["MountPoint"] as? String) ?? ""
        let fs = (dict["FilesystemName"] as? String) ?? (dict["FilesystemType"] as? String) ?? "Unknown"
        let total = (dict["TotalSize"] as? NSNumber)?.int64Value ?? (dict["Size"] as? NSNumber)?.int64Value ?? 0
        let free = (dict["FreeSpace"] as? NSNumber)?.int64Value ?? (dict["APFSContainerFree"] as? NSNumber)?.int64Value ?? 0
        let internalFlag = (dict["Internal"] as? Bool) ?? false
        let bus = ((dict["BusProtocol"] as? String) ?? "").lowercased()
        let isDiskImage = bus.contains("disk image") || ((dict["VirtualOrPhysical"] as? String)?.lowercased() == "virtual")

        let record = DiskInfoRecord(
            deviceIdentifier: devId,
            volumeName: volName,
            volumeUUID: volUUID,
            partitionUUID: partUUID,
            mountPoint: mp,
            filesystem: fs,
            totalBytes: total,
            freeBytes: free,
            isExternal: !internalFlag,
            isInternal: internalFlag,
            isDiskImage: isDiskImage
        )
        if useCache {
            cacheLock.lock()
            infoCache[identifierOrUUIDOrPath] = (record, Date())
            cacheLock.unlock()
        }
        return record
    }

    public func attachedImages() -> [AttachedImageRecord] {
        let res = shell.run(executable: "/usr/bin/hdiutil", arguments: ["info", "-plist"], timeout: 8.0)
        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = dict["images"] as? [[String: Any]] else {
            return []
        }

        return images.compactMap { img in
            guard let path = img["image-path"] as? String else { return nil }
            let rawEntities = (img["system-entities"] as? [[String: Any]]) ?? []
            let entities = rawEntities.compactMap { ent -> AttachedImageEntity? in
                guard let dev = ent["dev-entry"] as? String else { return nil }
                return AttachedImageEntity(
                    devEntry: dev,
                    contentHint: (ent["content-hint"] as? String) ?? "",
                    mountPoint: (ent["mount-point"] as? String) ?? ""
                )
            }
            return AttachedImageRecord(imagePath: path, entities: entities)
        }
    }

    public func attachedImage(matching imagePath: String) -> AttachedImageRecord? {
        let targetReal = URL(fileURLWithPath: imagePath).resolvingSymlinksInPath().path
        return attachedImages().first {
            URL(fileURLWithPath: $0.imagePath).resolvingSymlinksInPath().path == targetReal
        }
    }

    public func mountedDevice(at mountPoint: String) -> String? {
        let res = shell.run(executable: "/sbin/mount", arguments: [], timeout: 5.0)
        guard res.exitCode == 0 else { return nil }
        let target = mountPoint.hasSuffix("/") ? String(mountPoint.dropLast()) : mountPoint
        for line in res.stdout.components(separatedBy: .newlines) {
            guard let onRange = line.range(of: " on "),
                  let parenRange = line.range(of: " (", range: onRange.upperBound..<line.endIndex) else {
                continue
            }
            let dev = String(line[..<onRange.lowerBound])
            let mp = String(line[onRange.upperBound..<parenRange.lowerBound])
            if mp == target {
                return dev
            }
        }
        return nil
    }

    public func detectMountCollision(for mountPoint: String) -> String? {
        let res = shell.run(executable: "/sbin/mount", arguments: [], timeout: 5.0)
        guard res.exitCode == 0 else { return nil }
        let target = mountPoint.hasSuffix("/") ? String(mountPoint.dropLast()) : mountPoint
        for line in res.stdout.components(separatedBy: .newlines) {
            guard let onRange = line.range(of: " on "),
                  let parenRange = line.range(of: " (", range: onRange.upperBound..<line.endIndex) else {
                continue
            }
            let mp = String(line[onRange.upperBound..<parenRange.lowerBound])
            if mp.hasPrefix(target + " ") {
                return mp
            }
        }
        return nil
    }

    public func fileSystemSpace(at path: String) -> DiskSpaceInfo? {
        guard FileManager.default.fileExists(atPath: path),
              let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let total = (attrs[.systemSize] as? NSNumber)?.int64Value,
              let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value,
              total > 0 else {
            return nil
        }
        return DiskSpaceInfo(freeBytes: free, totalBytes: total)
    }

    public func findBackingImages(at mountPoint: String) -> [String] {
        let url = URL(fileURLWithPath: mountPoint, isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
            .filter { $0.pathExtension.lowercased() == "sparsebundle" }
            .map { $0.lastPathComponent }
            .sorted()
    }
}
