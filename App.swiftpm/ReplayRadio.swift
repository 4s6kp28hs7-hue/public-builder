import AVFoundation
import Combine

// MARK: - Ascolto dei messaggi radio

@MainActor
final class RadioPlayer: ObservableObject {
    @Published private(set) var playing: String?
    @Published private(set) var failed: String?             // l'ultimo che non si è potuto ascoltare

    private var player: AVPlayer?
    private var watch: Set<AnyCancellable> = []

    func toggle(_ address: String) {
        if playing == address { return stop() }
        stop()
        guard let url = URL(string: address), url.scheme == "https" else {
            failed = address
            return
        }
        failed = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
        let item = AVPlayerItem(url: url)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.stop() }
            .store(in: &watch)
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in
                guard s == .failed else { return }
                self?.stop()
                self?.failed = address
            }
            .store(in: &watch)
        let p = AVPlayer(playerItem: item)
        player = p
        playing = address
        p.play()
    }

    func stop() {
        guard player != nil else { return }
        watch.removeAll()
        player?.pause()
        player = nil
        playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
