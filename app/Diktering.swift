import AVFoundation
import Foundation
import Speech

/// Håll mellanslag i chattrutan = prata in texten (svensk taligenkänning, på enheten när Macen klarar det).
/// Texten kommer löpande medan man pratar; släpp mellanslag så avslutas inspelningen.
///
/// Taligenkänningen delar upp talet i avsnitt: efter en paus kan den börja om med bara de nya orden, eller avsluta
/// tolkningen helt (färdigt resultat, eller felet "inget tal" efter tystnad). Det som redan tolkats får aldrig
/// försvinna: avslutade avsnitt sparas i `fardigt` och nya läggs efter, och så länge man håller mellanslag startas en
/// ny tolkning på samma mikrofonström i stället för att inspelningen tar slut.
final class Diktering: ObservableObject {
    @Published private(set) var lyssnar = false
    @Published var fel: String?

    private let motor = AVAudioEngine()
    private let las = NSLock()
    private var _begaran: SFSpeechAudioBufferRecognitionRequest?
    private var begaran: SFSpeechAudioBufferRecognitionRequest? {   // läses från ljudtråden (mikrofonens tap)
        get { las.lock(); defer { las.unlock() }; return _begaran }
        set { las.lock(); _begaran = newValue; las.unlock() }
    }
    private var uppgift: SFSpeechRecognitionTask?
    private let igenkannare = SFSpeechRecognizer(locale: Locale(identifier: "sv-SE")) ?? SFSpeechRecognizer()
    private var slutat = false
    private(set) var generation = 0        // resultat från en gammal tolkning (eller efter släpp) ignoreras
    private var fardigt = ""          // avsnitt som redan är tolkade klart
    private var senaste = ""          // senaste delresultatet i den pågående tolkningen
    private var felIRad = 0           // snabba omstarter utan något resultat emellan (skydd mot en loop)
    private var tolkningStart = Date.distantPast
    private var textUt: ((String) -> Void)?

    /// Startar inspelningen. `text` anropas med hela den hittills tolkade texten (på huvudtråden).
    func starta(text: @escaping (String) -> Void) {
        guard !lyssnar else { return }
        fel = nil
        slutat = false
        lyssnar = true
        generation += 1
        fardigt = ""; senaste = ""; felIRad = 0
        textUt = text
        if ProcessInfo.processInfo.environment["SKANNA_INGEN_MIK"] != nil { print("diktering: startar (ingen mik i test)"); return }
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.avbryt("Taligenkänning är inte tillåten – slå på den för \(Hem.appNamn) i Systeminställningar → Integritet och säkerhet → Taligenkänning.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.avbryt("Mikrofonen är inte tillåten – slå på den för \(Hem.appNamn) i Systeminställningar → Integritet och säkerhet → Mikrofon.")
                            return
                        }
                        guard !self.slutat else { self.lyssnar = false; return }   // mellanslag släpptes medan dialogen visades
                        self.spelaIn()
                    }
                }
            }
        }
    }

    private func spelaIn() {
        guard let ig = igenkannare, ig.isAvailable else { avbryt("Taligenkänningen är inte tillgänglig just nu."); return }
        let ingang = motor.inputNode
        let format = ingang.outputFormat(forBus: 0)
        ingang.removeTap(onBus: 0)
        ingang.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in self?.begaran?.append(buf) }
        motor.prepare()
        do { try motor.start() } catch { avbryt("Kunde inte starta mikrofonen: \(error.localizedDescription)"); return }
        nyTolkning()
    }

    /// En ny tolkning på samma mikrofonström (första gången, och efter att ett avsnitt avslutats medan man håller kvar).
    private func nyTolkning() {
        guard let ig = igenkannare else { return }
        let b = SFSpeechAudioBufferRecognitionRequest()
        b.shouldReportPartialResults = true
        if ig.supportsOnDeviceRecognition { b.requiresOnDeviceRecognition = true }   // stannar på Macen när det går
        b.addsPunctuation = true
        begaran = b
        generation += 1                   // sena svar från en tidigare tolkning ska inte räknas
        tolkningStart = Date()
        let gen = generation
        uppgift = ig.recognitionTask(with: b) { [weak self] res, err in
            DispatchQueue.main.async { self?.tolkat(gen: gen, text: res?.bestTranscription.formattedString, klar: res?.isFinal == true, fel: err != nil) }
        }
    }

    /// Ett svar från taligenkänningen (internt; testerna anropar den direkt).
    func tolkat(gen: Int, text t: String?, klar: Bool, fel: Bool) {
        guard gen == generation else { return }
        if let t {
            if Diktering.arNyttAvsnitt(fore: senaste, nu: t) { fardigt = Diktering.foga(fardigt, senaste) }
            senaste = t
            felIRad = 0
            textUt?(Diktering.foga(fardigt, senaste))
        }
        guard klar || fel else { return }
        // tolkningen är slut: spara det den hann med
        fardigt = Diktering.foga(fardigt, senaste)
        senaste = ""
        if !slutat && motor.isRunning {
            // håller kvar: lyssna vidare (också efter tystnad). Bara om tolkningen gång på gång dör direkt utan att
            // ge något ges det upp, så att ett trasigt läge inte loopar.
            felIRad = t == nil && Date().timeIntervalSince(tolkningStart) < 2 ? felIRad + 1 : 0
            if felIRad <= 4 { begaran?.endAudio(); nyTolkning(); return }
            self.fel = "Taligenkänningen slutade svara – släpp och håll mellanslag igen."
        }
        stang()
    }

    /// Mellanslag släppt: sluta lyssna, den sista tolkningen kommer strax efter.
    func stoppa() {
        slutat = true
        guard motor.isRunning else { if uppgift == nil { lyssnar = false }; return }
        motor.stop()
        motor.inputNode.removeTap(onBus: 0)
        begaran?.endAudio()
        lyssnar = false
    }

    /// Texten skickas: sluta lyssna och strunta i resultat som kommer senare (de skulle annars fylla fältet igen).
    func slapp() {
        generation += 1
        slutat = true
        uppgift?.cancel()
        stang()
    }

    private func stang() {
        if motor.isRunning { motor.stop(); motor.inputNode.removeTap(onBus: 0) }
        begaran = nil
        uppgift = nil
        lyssnar = false
    }

    private func avbryt(_ t: String) {
        fel = t
        generation += 1
        uppgift?.cancel()
        stang()
    }

    // MARK: Avsnitt (ren logik, testas i tester/ui)

    /// Två tolkningar fogade med mellanslag.
    static func foga(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespacesAndNewlines), b = b.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    /// Sant när taligenkänningen har börjat om med ett nytt avsnitt (bara de nya orden) i stället för att rätta det
    /// förra: texten blev kortare och börjar inte som förut, eller krympte till hälften eller mindre.
    static func arNyttAvsnitt(fore: String, nu: String) -> Bool {
        let ord = { (s: String) in s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let f = ord(fore), n = ord(nu)
        guard f.count >= 2, n.count < f.count else { return false }
        return n.first != f.first || n.count * 2 <= f.count
    }
}
