import SwiftUI

struct Editor: View {
  @ObservedObject var model: Library
  @State var p: Profile
  @Environment(\.dismiss) var dismiss
  @State var page = 0
  @State var error = ""
  var body: some View {
    VStack(spacing: 16) {
      HStack {
        Label(
          model.profiles.contains(where: { $0.id == p.id }) ? "Editar túnel" : "Novo túnel",
          systemImage: "point.3.connected.trianglepath.dotted"
        ).font(.title2.bold())
        Spacer()
      }
      Picker("", selection: $page) {
        Text("Servidor").tag(0)
        Text("Encaminhamentos · \(p.rules.count)").tag(1)
        Text("Avançado").tag(2)
      }.labelsHidden().pickerStyle(.segmented)
      if page == 0 { server } else if page == 1 { forwarding } else { advanced }
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      HStack {
        Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Guardar") {
          do {
            _ = try p.arguments(socket: "test")
            model.update(p)
            dismiss()
          } catch { self.error = error.localizedDescription }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 610, height: 540).tint(peach).preferredColorScheme(.dark)
  }
  var server: some View {
    Form {
      Section("Identificação") {
        TextField("Nome", text: $p.name, prompt: Text("Base de dados"))
        TextField("Etiquetas", text: $p.tags, prompt: Text("Trabalho, Produção"))
      }
      Section("SSH") {
        HStack {
          TextField("Servidor", text: $p.host, prompt: Text("Host ou alias SSH"))
          Menu("Aliases") {
            ForEach(model.aliases(), id: \.self) { alias in
              Button(alias) {
                p.host = alias
                if p.name.isEmpty { p.name = alias }
              }
            }
          }.fixedSize()
        }
        TextField("Porta", text: $p.port, prompt: Text("Predefinida do SSH"))
        TextField("Utilizador", text: $p.user, prompt: Text("Predefinido do SSH"))
        HStack {
          TextField("Chave privada", text: $p.key, prompt: Text("Automática"))
          Button("Escolher…") {
            let panel = NSOpenPanel()
            panel.directoryURL = URL.homeDirectory.appending(path: ".ssh")
            if panel.runModal() == .OK { p.key = panel.url?.path ?? "" }
          }
        }
      }
      Toggle("Ligar ao abrir a aplicação", isOn: $p.auto).disabled(model.sharedFile != nil)
      Toggle("Voltar a ligar após interrupção", isOn: $p.retry)
    }.formStyle(.grouped)
  }
  var forwarding: some View {
    ScrollView {
      ForEach($p.rules) { $rule in
        VStack(spacing: 12) {
          HStack {
            Toggle(
              "Ativa", isOn: Binding(get: { rule.disabled != true }, set: { rule.disabled = !$0 })
            ).fixedSize()
            Picker("", selection: $rule.mode) {
              ForEach(Mode.allCases, id: \.self) { m in Text(m.title).tag(m) }
            }.labelsHidden().pickerStyle(.segmented)
            Button {
              p.rules.removeAll { $0.id == rule.id }
            } label: {
              Image(systemName: "trash")
            }
          }
          HStack {
            Text(rule.mode == .remote ? "Escuta remota" : "Escuta local").frame(
              width: 110, alignment: .leading)
            TextField("Endereço", text: $rule.bind)
            TextField("Porta", text: $rule.port).frame(width: 92)
          }
          if rule.mode != .socks {
            HStack {
              Text(rule.mode == .remote ? "Destino local" : "Destino remoto").frame(
                width: 110, alignment: .leading)
              TextField("Servidor", text: $rule.destination)
              TextField("Porta", text: $rule.target).frame(width: 92)
            }
          }
          if !["127.0.0.1", "localhost", "[::1]"].contains(rule.bind) {
            Text("Esta escuta pode ficar acessível a outros dispositivos.").foregroundStyle(.orange)
          }
        }.padding().background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 16))
      }
      Button("Adicionar regra", systemImage: "plus") { p.rules.append(Rule()) }
      Text("Sem regras, são usados os encaminhamentos definidos na configuração SSH.")
        .foregroundStyle(.secondary)
    }.textFieldStyle(.roundedBorder).frame(maxHeight: .infinity)
  }
  var advanced: some View {
    Form {
      TextField("ProxyJump", text: $p.jump, prompt: Text("utilizador@bastião:22"))
      Toggle("Compressão", isOn: $p.compression)
      Toggle("Encaminhar agente SSH para um servidor de confiança", isOn: $p.agent)
      Section("Opções OpenSSH · uma por linha, por exemplo ServerAliveInterval=30") {
        TextEditor(text: $p.options).font(.body.monospaced()).frame(height: 95)
        Text(Profile.allowed.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
      }
    }.formStyle(.grouped)
  }
}
