import Foundation
import Observation

enum TVSceneStep: Codable, Equatable, Sendable {
    case switchInput(String)
    case launchApp(String)
    case setVolume(Int)
    case setPictureMode(String)
    case screenOff
    case mute(Bool)

    var summary: String {
        switch self {
        case .switchInput(let inputId):
            return "Input \(inputId)"
        case .launchApp(let appId):
            return "Launch \(appId)"
        case .setVolume(let volume):
            return "Volume \(volume)"
        case .setPictureMode(let mode):
            return "\(mode.capitalized) picture"
        case .screenOff:
            return "Screen Off"
        case .mute(let muted):
            return muted ? "Mute" : "Unmute"
        }
    }
}

struct TVScene: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var symbol: String
    var steps: [TVSceneStep]

    init(
        id: String = UUID().uuidString,
        name: String,
        symbol: String,
        steps: [TVSceneStep]
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.steps = steps
    }
}

struct CommandAction: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let run: @MainActor () -> Void
}

@MainActor
@Observable
final class SceneStore {
    static let storageKey = "tvbar.scenes"

    static let defaultScenes: [TVScene] = [
        TVScene(
            id: "scene.movie-night",
            name: "Movie Night",
            symbol: "film",
            steps: [
                .setPictureMode("cinema"),
                .setVolume(22),
            ]
        ),
        TVScene(
            id: "scene.gaming",
            name: "Gaming",
            symbol: "gamecontroller",
            steps: [
                .setPictureMode("game"),
                .setVolume(18),
            ]
        ),
        TVScene(
            id: "scene.audio-only",
            name: "Audio Only",
            symbol: "moon.zzz.fill",
            steps: [
                .screenOff,
            ]
        ),
    ]

    private(set) var scenes: [TVScene] = []
    private(set) var runningSceneId: String?

    @ObservationIgnored
    private let defaults: UserDefaults

    @ObservationIgnored
    private var runTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func run(_ scene: TVScene, client: WebOSClient) {
        runTask?.cancel()
        runningSceneId = scene.id

        let steps = scene.steps
        runTask = Task { @MainActor [weak self, weak client] in
            defer {
                if self?.runningSceneId == scene.id {
                    self?.runningSceneId = nil
                }
                self?.runTask = nil
            }

            for (index, step) in steps.enumerated() {
                guard !Task.isCancelled, let client else { return }
                Self.execute(step, on: client)

                if index + 1 < steps.count {
                    try? await Task.sleep(for: .milliseconds(350))
                }
            }
        }
    }

    func add(_ scene: TVScene) {
        if let index = scenes.firstIndex(where: { $0.id == scene.id }) {
            scenes[index] = scene
        } else {
            scenes.append(scene)
        }
        save()
    }

    func remove(id: String) {
        let beforeCount = scenes.count
        scenes.removeAll { $0.id == id }
        if scenes.count != beforeCount {
            save()
        }
    }

    private static func execute(_ step: TVSceneStep, on client: WebOSClient) {
        switch step {
        case .switchInput(let inputId):
            client.switchInput(inputId)
        case .launchApp(let appId):
            client.launchApp(appId)
        case .setVolume(let volume):
            client.setVolume(volume)
        case .setPictureMode(let mode):
            client.setPictureMode(mode)
        case .screenOff:
            client.turnOffScreen()
        case .mute(let muted):
            client.isMuted = muted
            client.request(uri: "ssap://audio/setMute", payload: ["mute": muted])
        }
    }

    private func load() {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([TVScene].self, from: data) {
            scenes = decoded
        } else {
            scenes = Self.defaultScenes
            save()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(scenes) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
