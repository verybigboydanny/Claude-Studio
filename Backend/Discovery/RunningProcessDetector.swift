import Foundation

/// Decides which profiles are running, by process arguments (verified mechanism: a profile runs as
/// `Claude.app/Contents/MacOS/Claude --user-data-dir=<its data directory>`; the default instance
/// runs the same binary without that argument). Several profiles can run at once.
///
/// Only Claude's own main processes are kept from the process list, immediately and in memory.
/// Nothing from other processes is stored, logged or returned.
protocol ProcessCommandListing: Sendable {
    /// One full command line per process.
    func commandLines() throws -> [String]
}

struct ProcessStatEntry: Sendable, Equatable {
    let pid: Int32
    let ppid: Int32
    let cpuPercent: Double
    let memoryBytes: UInt64
    let command: String
}

protocol ProcessStatListing: Sendable {
    func statEntries() throws -> [ProcessStatEntry]
}

struct PSProcessListing: ProcessCommandListing, ProcessStatListing {
    func commandLines() throws -> [String] {
        try runPS(["-axww", "-o", "command="])
    }

    func statEntries() throws -> [ProcessStatEntry] {
        let lines = try runPS(["-axww", "-o", "pid=,ppid=,%cpu=,rss=,command="])
        var entries: [ProcessStatEntry] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 5,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let cpu = Double(parts[2]),
                  let rssKB = UInt64(parts[3]) else { continue }
            entries.append(ProcessStatEntry(
                pid: pid,
                ppid: ppid,
                cpuPercent: cpu,
                memoryBytes: rssKB * 1_024,
                command: String(parts[4])))
        }
        return entries
    }

    private func runPS(_ arguments: [String]) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = arguments // fixed arguments; nothing user-provided
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw StudioError.storageUnavailable(underlying: "Could not list processes: \(error.localizedDescription)")
        }
        // Read before waiting so a full pipe cannot deadlock.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw StudioError.storageUnavailable(underlying: "Could not list processes (status \(process.terminationStatus)).")
        }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}

enum ClaudeProcessParser {
    struct MainProcess: Equatable, Sendable {
        /// The value of `--user-data-dir=`, or `nil` for the default instance.
        let userDataDirectory: String?
    }

    private static let mainExecutable = "Claude.app/Contents/MacOS/Claude"
    private static let userDataArgument = "--user-data-dir="

    /// Claude's main (non-helper) processes. Helpers carry `--type=...` and a different path.
    static func mainProcesses(in lines: [String]) -> [MainProcess] {
        var result: [MainProcess] = []
        for line in lines {
            guard line.contains(mainExecutable), !line.contains(" --type=") else { continue }
            guard let range = line.range(of: userDataArgument) else {
                result.append(MainProcess(userDataDirectory: nil))
                continue
            }
            var value = String(line[range.upperBound...])
            if let next = value.range(of: " --") { value = String(value[..<next.lowerBound]) }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            result.append(MainProcess(userDataDirectory: trimmed.isEmpty ? nil : trimmed))
        }
        return result
    }
}

protocol RunningProfileDetecting: Sendable {
    /// The ids of running profiles among `profiles`, or `nil` if it could not be determined.
    func runningProfileIDs(among profiles: [DiscoveredProfile]) -> Set<ProfileID>?
    func resourceUsage(among profiles: [DiscoveredProfile]) -> [ProfileID: ProfileResourceUsage]
    func launchProfile(_ profile: DiscoveredProfile) throws
    func terminateProfile(_ profileID: ProfileID, among profiles: [DiscoveredProfile]) throws
}

extension RunningProfileDetecting {
    func resourceUsage(among profiles: [DiscoveredProfile]) -> [ProfileID: ProfileResourceUsage] { [:] }
    func launchProfile(_ profile: DiscoveredProfile) throws {}
    func terminateProfile(_ profileID: ProfileID, among profiles: [DiscoveredProfile]) throws {}
}

struct RunningProfileDetector: RunningProfileDetecting {
    let listing: any ProcessCommandListing

    init(listing: any ProcessCommandListing = PSProcessListing()) {
        self.listing = listing
    }

    func runningProfileIDs(among profiles: [DiscoveredProfile]) -> Set<ProfileID>? {
        guard let lines = try? listing.commandLines() else { return nil }
        let processes = ClaudeProcessParser.mainProcesses(in: lines)

        let directoryToID = Self.directoryMap(for: profiles)
        var running: Set<ProfileID> = []
        for process in processes {
            guard let directory = process.userDataDirectory else {
                if profiles.contains(where: { $0.id == .defaultInstance }) { running.insert(.defaultInstance) }
                continue
            }
            if let id = directoryToID[Self.normalized(directory)] { running.insert(id) }
        }
        return running
    }

    func resourceUsage(among profiles: [DiscoveredProfile]) -> [ProfileID: ProfileResourceUsage] {
        guard let statListing = listing as? any ProcessStatListing,
              let entries = try? statListing.statEntries() else {
            return [:]
        }
        let pidMap = Self.profilePIDMap(entries: entries, profiles: profiles)
        var aggregated: [ProfileID: (cpu: Double, memory: UInt64, count: Int)] = [:]
        for entry in entries {
            guard let profileID = pidMap[entry.pid] else { continue }
            var current = aggregated[profileID] ?? (0, 0, 0)
            current.cpu += entry.cpuPercent
            current.memory += entry.memoryBytes
            current.count += 1
            aggregated[profileID] = current
        }
        return aggregated.mapValues {
            ProfileResourceUsage(cpuPercent: $0.cpu, memoryBytes: $0.memory, processCount: $0.count)
        }
    }

    func launchProfile(_ profile: DiscoveredProfile) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if profile.kind == .defaultInstance {
            process.arguments = ["-n", "-a", "/Applications/Claude.app"]
        } else if let launcher = profile.launcherURL {
            process.arguments = ["-n", "-a", launcher.path]
        } else if let dataDir = profile.dataDirectory {
            process.arguments = ["-n", "-a", "/Applications/Claude.app", "--args", "--user-data-dir=\(dataDir.path)"]
        } else {
            throw StudioError.notFound
        }
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw StudioError.storageUnavailable(underlying: "Could not launch \(profile.nativeName): \(error.localizedDescription)")
        }
        guard process.terminationStatus == 0 else {
            throw StudioError.storageUnavailable(underlying: "Could not launch \(profile.nativeName).")
        }
    }

    func terminateProfile(_ profileID: ProfileID, among profiles: [DiscoveredProfile]) throws {
        guard let statListing = listing as? any ProcessStatListing,
              let entries = try? statListing.statEntries() else {
            return
        }
        let pidMap = Self.profilePIDMap(entries: entries, profiles: profiles)
        // Terminate main processes first (or all belonging to that profile).
        let targetPIDs = entries.filter { pidMap[$0.pid] == profileID }.map(\.pid)
        for pid in targetPIDs {
            _ = Darwin.kill(pid, SIGTERM)
        }
    }

    private static func directoryMap(for profiles: [DiscoveredProfile]) -> [String: ProfileID] {
        var directoryToID: [String: ProfileID] = [:]
        for profile in profiles {
            if let directory = profile.dataDirectory, profile.kind == .managed {
                directoryToID[normalized(directory.path)] = profile.id
            }
        }
        return directoryToID
    }

    private static func profilePIDMap(entries: [ProcessStatEntry], profiles: [DiscoveredProfile]) -> [Int32: ProfileID] {
        let directoryToID = directoryMap(for: profiles)
        let hasDefault = profiles.contains(where: { $0.id == .defaultInstance })

        var pidToProfile: [Int32: ProfileID] = [:]
        for entry in entries {
            let parsed = ClaudeProcessParser.mainProcesses(in: [entry.command])
            guard let main = parsed.first else { continue }
            if let dir = main.userDataDirectory {
                if let id = directoryToID[normalized(dir)] {
                    pidToProfile[entry.pid] = id
                }
            } else if hasDefault {
                pidToProfile[entry.pid] = .defaultInstance
            }
        }

        // Propagate from main Claude processes to their child/helper processes.
        var changed = true
        while changed {
            changed = false
            for entry in entries where pidToProfile[entry.pid] == nil {
                if let parentProfile = pidToProfile[entry.ppid] {
                    pidToProfile[entry.pid] = parentProfile
                    changed = true
                }
            }
        }
        return pidToProfile
    }

    private static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardized.path
    }
}
