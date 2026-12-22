import ServiceManagement
import SwiftUI

let peach = Color(red: 0.98, green: 0.65, blue: 0.43)
struct ProductIcon: View {
  let size: CGFloat
  var body: some View {
    Image(nsImage: NSApplication.shared.applicationIconImage)
      .resizable().interpolation(.high).scaledToFit()
      .frame(width: size, height: size)
      .accessibilityLabel("Tunnel Glass")
  }
}

final class Lifecycle: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    Library.shared.observeNetwork()
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let model = Library.shared
    if model.sessions.isEmpty { return .terminateNow }
    model.shutdown { DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) } }
    return .terminateLater
  }
}
@main struct TunnelGlass: App {
  @StateObject var library = Library.shared
  @NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle
  var body: some Scene {
    Window("Tunnel Glass", id: "main") {
      Dashboard(model: library)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 930, height: 590)
    MenuBarExtra {
      Quick(model: library)
    } label: {
      Image(nsImage: MenuIcon.image).renderingMode(.template).accessibilityLabel("Tunnel Glass")
      if library.connected > 0 { Text("\(library.connected)") }
    }.menuBarExtraStyle(.window)
  }
}

struct Quick: View {
  @ObservedObject var model: Library
  @Environment(\.openWindow) var open
  var body: some View {
    VStack(spacing: 14) {
      HStack {
        ProductIcon(size: 34)
        Text("Tunnel Glass").font(.headline)
        Spacer()
        Text("\(model.connected) ligados").foregroundStyle(.secondary)
      }
      if !model.active.isEmpty {
        ScrollView {
          ForEach(model.active) { p in
            HStack {
              VStack(alignment: .leading) {
                Text(p.name).lineLimit(1)
                Text(model.status(p)).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Toggle(
                p.name,
                isOn: Binding(
                  get: { model.running(p) }, set: { $0 ? model.start(p) : model.stop(p) })
              ).labelsHidden().toggleStyle(.switch)
            }.padding(9).background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
          }
        }.frame(height: min(320, CGFloat(model.active.count) * 60))
        HStack {
          Button("Ligar todos") { model.active.forEach(model.start) }
          Button("Desligar todos") { model.active.forEach(model.stop) }
        }
      }
      Divider()
      HStack {
        Button("Gerir túneis") {
          open(id: "main")
          NSApp.activate(ignoringOtherApps: true)
        }
        Spacer()
        Button("Sair") {
          model.active.forEach(model.stop)
          NSApp.terminate(nil)
        }
      }
    }.padding(18).frame(width: 340).tint(peach).preferredColorScheme(.dark)
  }
}

struct Dashboard: View {
  @ObservedObject var model: Library
  @State var query = ""
  @State var tag = ""
  @State var selected: UUID?
  @State var editing: Profile?
  @State var trash = false
  @State var confirm = false
  @State var login = SMAppService.mainApp.status == .enabled

  var items: [Profile] {
    model.profiles.filter {
      $0.trash == trash && (tag.isEmpty || $0.labels.contains(tag))
        && (query.isEmpty
          || ($0.name + " " + $0.endpoint + " " + $0.tags).localizedCaseInsensitiveContains(query))
    }.sorted { $0.pin && !$1.pin }
  }
  var current: Profile? { items.first { $0.id == selected } ?? items.first }
  var body: some View {
    VStack(spacing: 18) {
      HStack(spacing: 12) {
        ProductIcon(size: 48)
        VStack(alignment: .leading) {
          Text("Tunnel Glass").font(.title2.bold())
          Text("\(model.connected) ligados  ·  \(model.active.count) perfis").foregroundStyle(
            .secondary)
        }
        Spacer()
        Button("Novo túnel", systemImage: "plus") { editing = Profile() }.buttonStyle(
          .glassProminent)
        Menu {
          Button("Importar perfis…") {
            model.loadFile()
            trash = false
            tag = ""
            query = ""
          }
          if model.sharedFile == nil {
            Button("Sincronizar por pasta…") { model.selectSharedFile() }.disabled(
              !model.sessions.isEmpty || !model.pending.isEmpty || model.blocked)
          } else {
            Button("Voltar à biblioteca local") { model.useLocal() }.disabled(
              !model.sessions.isEmpty || !model.pending.isEmpty)
          }
          Button("Exportar todos…") { model.export(model.active) }
          Divider()
          Button(trash ? "Mostrar túneis" : "Lixo") {
            trash.toggle()
            tag = ""
            query = ""
          }
          Toggle(
            "Abrir ao iniciar sessão",
            isOn: Binding(
              get: { login },
              set: { value in
                do {
                  if value {
                    try SMAppService.mainApp.register()
                  } else {
                    try SMAppService.mainApp.unregister()
                  }
                  login = SMAppService.mainApp.status == .enabled
                } catch { model.message = error.localizedDescription }
              }))
          Button("Sair") { NSApp.terminate(nil) }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize()
      }.padding(.leading, 60)
      HStack(spacing: 16) {
        sidebar
        if let p = current {
          details(p).id(p.id)
        } else {
          VStack(spacing: 16) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 46)).foregroundStyle(
              peach)
            Text(
              trash
                ? "Lixo vazio" : model.active.isEmpty ? "Cria o primeiro túnel" : "Sem resultados"
            ).font(.title2.bold())
            if !trash && model.active.isEmpty {
              Text("Configura um servidor SSH e adiciona as portas a encaminhar.").foregroundStyle(
                .secondary)
              Button("Novo túnel", systemImage: "plus") { editing = Profile() }.buttonStyle(.glass)
            } else {
              Button("Ver todos") {
                trash = false
                tag = ""
                query = ""
              }
            }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
    }.padding(22).frame(minWidth: 840, minHeight: 520)
      .background(
        LinearGradient(
          colors: [
            Color(red: 0.13, green: 0.13, blue: 0.16), Color(red: 0.055, green: 0.06, blue: 0.08),
          ], startPoint: .topLeading, endPoint: .bottomTrailing
        ).opacity(0.86)
      )
      .background(.ultraThinMaterial).preferredColorScheme(.dark).tint(peach)
      .onChange(of: editing?.id) { _, value in model.isEditing = value != nil }
      .sheet(
        item: $editing,
        onDismiss: {
          trash = false
          tag = ""
          query = ""
        }
      ) { Editor(model: model, p: $0) }
      .alert(
        "Tunnel Glass",
        isPresented: Binding(get: { model.message != nil }, set: { _ in model.message = nil })
      ) {
        Button("OK") {}
      } message: {
        Text(model.message ?? "")
      }

      .onAppear {
        if !model.started {
          model.started = true
          if model.sharedFile == nil { model.active.filter(\.auto).forEach(model.start) }
        }
      }
  }
  var sidebar: some View {
    VStack(spacing: 12) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Pesquisar túneis", text: $query).textFieldStyle(.plain)
      }.padding(10).background(.white.opacity(0.07), in: Capsule())
      if trash {
        Button("Sair do lixo") { trash = false }
      } else {
        Picker("Etiqueta", selection: $tag) {
          Text("Todos os túneis").tag("")
          ForEach(Set(model.active.flatMap(\.labels)).sorted(), id: \.self) { Text($0).tag($0) }
        }.labelsHidden()
      }
      ScrollView {
        LazyVStack(spacing: 6) {
          ForEach(items) { p in
            Group {
              HStack {
                Circle().fill(color(p)).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 4) {
                  Text(p.name).fontWeight(.semibold)
                  Text(p.endpoint).font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                if p.pin { Image(systemName: "pin.fill").foregroundStyle(peach) }
                if !trash {
                  Button {
                    toggle(p)
                  } label: {
                    Image(systemName: model.running(p) ? "stop.circle" : "play.circle").font(
                      .title2)
                  }.buttonStyle(.plain)
                }
              }.padding(11).background(
                current?.id == p.id ? peach.opacity(0.17) : .white.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 12)
              ).contentShape(Rectangle())
            }.onTapGesture { selected = p.id }
          }
        }
      }
      if !trash {
        HStack {
          Button("Ligar · \(items.count)") { items.forEach(model.start) }
          Button("Desligar") { items.forEach(model.stop) }
        }.disabled(items.isEmpty).buttonStyle(.glass)
      }
    }.padding(14).frame(width: 290).background(
      .black.opacity(0.19), in: RoundedRectangle(cornerRadius: 20))
  }
  func color(_ p: Profile) -> Color {
    if let session = model.sessions[p.id], session.connected {
      return session.waiting.isEmpty ? .mint : peach
    }
    if model.errors.contains(p.id) { return .red }
    return model.running(p) ? peach : .gray
  }
  func toggle(_ p: Profile) { model.running(p) ? model.stop(p) : model.start(p) }
  func details(_ p: Profile) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        VStack(alignment: .leading, spacing: 6) {
          Text(p.name).font(.title.bold()).lineLimit(1)
          Text(p.endpoint).font(.body.monospaced()).foregroundStyle(.secondary).textSelection(
            .enabled)
        }
        Spacer()
        if trash {
          Button("Recuperar") {
            var v = p
            v.trash = false
            model.update(v)
          }
          Button("Eliminar") { confirm = true }.alert(
            "Eliminar definitivamente?", isPresented: $confirm
          ) {
            Button("Eliminar", role: .destructive) {
              model.save(model.profiles.filter { $0.id != p.id })
            }
            Button("Cancelar", role: .cancel) {}
          }
        } else {
          Button(model.running(p) ? "Desligar" : "Ligar", systemImage: "power") { toggle(p) }
            .buttonStyle(.glassProminent)
          Button("Editar") { editing = p }.disabled(model.running(p)).buttonStyle(.glass)
          Menu {
            Button(p.pin ? "Desafixar" : "Fixar") {
              var v = p
              v.pin.toggle()
              model.update(v)
            }
            Button("Duplicar") {
              var v = p
              v.id = UUID()
              v.name += " · cópia"
              v.auto = false
              editing = v
            }
            Button("Exportar…") { model.export([p]) }
            Button("Mover para o lixo", role: .destructive) {
              model.stop(p)
              var v = p
              v.trash = true
              model.update(v)
            }
          } label: {
            Image(systemName: "ellipsis")
          }.menuStyle(.borderlessButton).fixedSize()
        }
      }
      HStack {
        Circle().fill(color(p)).frame(width: 9, height: 9)
        Text(model.status(p))
        Spacer()
        Text(p.tags).foregroundStyle(peach).lineLimit(1)
      }
      if let s = model.sessions[p.id], !s.waiting.isEmpty {
        Text("As portas ocupadas ficam em espera e serão ativadas quando estiverem livres.")
          .foregroundStyle(peach).font(.callout)
      }
      Text("ENCAMINHAMENTOS").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
      ScrollView {
        if p.rules.isEmpty { Text("Configuração OpenSSH") }
        if let hint = p.keyHint, p.key.isEmpty {
          Text(
            "Chave de origem: \(hint). Escolhe o ficheiro em Editar se a chave não estiver no agente SSH."
          ).foregroundStyle(peach)
        }
        ForEach(p.rules) { rule in
          HStack {
            Text(rule.mode.title).foregroundStyle(peach).frame(width: 60)
            VStack(alignment: .leading) {
              Text(rule.bind + ":" + rule.port)
              if rule.disabled == true {
                Text("Inativa").font(.caption)
              } else if model.waiting(rule, in: p) {
                Text(model.refused(rule, in: p) ? "Recusada pelo servidor" : "Em espera").font(.caption).foregroundStyle(peach)
              } else if model.sessions[p.id]?.connected == true {
                Text("Ativa").font(.caption).foregroundStyle(.mint)
              }
            }
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(rule.mode == .socks ? "SOCKS 5" : rule.destination + ":" + rule.target)
            Spacer()
          }.font(.body.monospaced()).textSelection(.enabled).padding(14).background(
            .white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
        }
      }.frame(maxHeight: .infinity)
      Text("ATIVIDADE").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
      ScrollView {
        let log = model.sessions[p.id]?.log ?? model.logs[p.id] ?? ""
        Text(log.isEmpty ? model.status(p) : log).font(.caption.monospaced()).foregroundStyle(
          .secondary
        ).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }.padding(14).frame(height: 130).background(
        .black.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
    }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
