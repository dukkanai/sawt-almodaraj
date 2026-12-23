import SwiftUI

struct Player: Decodable, Identifiable {
    let id, name: String
    let choice: String?
    let points: Int?
}
struct Room: Decodable {
    let code, phase: String
    let serverTime, closeAt, resultAt: Double?
    let host: Bool
    let answered: Int
    let mine, answer: String?
    let players: [Player]
}
struct Join: Decodable { let token: String; let room: Room }
struct APIError: Decodable { let code: String }
struct CallError: Error { let code: String }

@MainActor final class MatchModel: ObservableObject {
    @Published var endpoint = ""
    @Published var name = ""
    @Published var code = ""
    @Published var room: Room?
    @Published var info = ""
    @Published var connected = true
    @Published var busy = false
    private var base: URL?
    private var token: String?
    private var refreshing = false

    func label(_ value: String?) -> String {
        switch value {
        case "defence": return "دفاع"
        case "midfield": return "وسط"
        case "attack": return "هجوم"
        case "none": return "لا تبديل"
        default: return "لم يثبّت توقعًا"
        }
    }
    private func request<T:Decodable>(_ path: String, body: [String:String]? = nil) async throws -> T {
        guard let base else { throw CallError(code:"invalid_url") }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = path
        guard let url = components?.url else { throw CallError(code:"invalid_url") }
        var req = URLRequest(url:url, timeoutInterval:8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField:"Authorization") }
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data,response) = try await URLSession.shared.data(for:req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CallError(code:(try? JSONDecoder().decode(APIError.self,from:data).code) ?? "network")
        }
        return try JSONDecoder().decode(T.self,from:data)
    }
    private func describe(_ e: Error) -> String {
        switch (e as? CallError)?.code {
        case "invalid_url": return "أدخل عنوان خادم آمن يبدأ بـ HTTPS."
        case "invalid_name": return "أدخل اسمًا من حرف إلى ٢٤ حرفًا."
        case "room_not_found": return "ما لقينا الغرفة. اتأكد من الكود."
        case "room_full": return "الغرفة امتلأت."
        case "already_started": return "الجولة بدأت بالفعل."
        case "invite_first": return "انتظر انضمام صاحبك قبل البداية."
        case "closed": return "اتقفل وقت التوقع."
        case "already_answered": return "توقعك اتثبت من قبل."
        default: return "تعذر الاتصال. حاول مجددًا."
        }
    }
    func enter(join: Bool) async {
        guard !busy else { return }
        busy=true; defer { busy=false }
        info=""
        do {
            let address = endpoint.trimmingCharacters(in:.whitespacesAndNewlines)
            guard let url=URL(string:address), url.scheme=="https", url.host != nil,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw CallError(code:"invalid_url")
            }
            base=url
            let cleaned = code.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
            if join && cleaned.range(of:"^[A-F0-9]{10}$",options:.regularExpression)==nil {
                throw CallError(code:"room_not_found")
            }
            let result:Join = try await request(join ? "/rooms/" + cleaned + "/join" : "/rooms",body:["name":name])
            token=result.token; room=result.room; connected=true
        } catch { info=describe(error) }
    }
    func refresh() async {
        guard let r=room, !busy, !refreshing else { return }
        refreshing=true; defer { refreshing=false }
        do {
            let next:Room=try await request("/rooms/" + r.code)
            if room?.code == r.code && !busy && (next.serverTime ?? 0) >= (room?.serverTime ?? 0) {
                room=next; connected=true
            }
        } catch { if !busy { connected=false } }
    }
    func act(_ action: String, choice: String? = nil) async {
        guard let r=room, !busy else { return }
        busy=true; info=""; defer{ busy=false }
        do {
            let next:Room=try await request("/rooms/" + r.code + "/" + action,
                                            body:choice.map{["choice":$0]} ?? [:])
            room=next; connected=true
            if action=="pick" { info="اتثبّت توقّعك." }
        } catch { info=describe(error) }
    }
    func leave(){if !busy { room=nil; token=nil; info="" }}
}

@main struct SawtApp: App {
    var body: some Scene { WindowGroup { MainView().environment(\.layoutDirection,.rightToLeft) } }
}

struct MainView: View {
    @StateObject private var model = MatchModel()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text("صوت المدرّج").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("تجربة خاصة • مباراة وهمية").foregroundStyle(.secondary)
                    if let room=model.room { game(room) } else { entry }
                    if !model.info.isEmpty { Text(model.info).font(.body).accessibilityAddTraits(.updatesFrequently) }
                }.padding(24).frame(maxWidth:540,alignment:.leading)
            }
            .background(Color(red:0.04,green:0.09,blue:0.15).ignoresSafeArea())
        }.preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                await model.refresh()
                do { try await Task.sleep(nanoseconds:1_200_000_000) } catch { return }
            }
        }
    }
    var entry: some View {
        VStack(alignment:.leading,spacing:14) {
            TextField("عنوان الخادم الآمن",text:$model.endpoint).textContentType(.URL).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("اسمك في الغرفة",text:$model.name)
            Button("افتح غرفة مجانية") { Task { await model.enter(join:false) } }.buttonStyle(.borderedProminent)
            Divider()
            TextField("كود الدعوة",text:$model.code).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("انضم بكود الدعوة") { Task { await model.enter(join:true) } }.buttonStyle(.bordered)
        }.textFieldStyle(.roundedBorder).disabled(model.busy)
    }
    func game(_ room: Room) -> some View {
        VStack(alignment:.leading,spacing:15) {
            Text("الأزرق ٠ · ٠ الذهبي").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if !model.connected { Text("انقطع الاتصال. بنحاول نرجعك تلقائيًا.").foregroundStyle(.orange) }
            ShareLink(item:room.code) { Label("شارك كود الغرفة",systemImage:"square.and.arrow.up") }
            Text("الكود: \(room.code)").monospaced().textSelection(.enabled)
            Text("في الغرفة \(room.players.count) من ١٠").foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:12) {
                Text("لو أنا المدرّب").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                switch room.phase {
                case "waiting":
                    Text("انتظار انضمام الأصحاب")
                    if room.host { Button("ابدأ الجولة") { Task{await model.act("start")} }
                        .buttonStyle(.borderedProminent).disabled(model.busy || room.players.count<2) }
                case "open":
                    Text("أول تبديل للفريق الأزرق لحد الدقيقة ٦٥؟").font(.headline)
                    Text("ثبّت \(room.answered) من \(room.players.count)")
                    if let selection=room.mine { Text("توقّعك محفوظ وسرّي: \(model.label(selection))") }
                    else {
                        ForEach(["defence","midfield","attack","none"],id:\.self) { option in
                            Button(model.label(option)){Task{ await model.act("pick",choice:option) }}
                                .buttonStyle(.bordered).disabled(model.busy || !model.connected)
                        }
                    }
                default:
                    if room.phase=="settled" { Text("النتيجة: أول تبديل كان في الهجوم.").font(.headline) }
                    else { Text("التوقعات اتكشفت؛ منتظرين التبديل.").font(.headline) }
                    ForEach(room.players) { p in
                        VStack(alignment:.leading) {
                            Text(p.name).bold()
                            Text(model.label(p.choice))
                            if let points=p.points { Text("النقاط: \(points)") }
                        }.accessibilityElement(children:.combine)
                    }
                    if room.phase=="settled" {
                        let winners=room.players.filter{$0.points==1}
                        Text(winners.count==1 ? "الفائز: " + (winners.first?.name ?? "") :
                            winners.isEmpty ? "ما في توقع صحيح" : "تعادل أصحاب التوقع الصحيح").bold()
                    }
                }
            }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
             .background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:20))
            Button("اخرج من الغرفة") { model.leave() }.disabled(model.busy)
        }
    }
}
