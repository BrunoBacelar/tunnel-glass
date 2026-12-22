# Tunnel Glass

[Site oficial](https://brunobacelar.github.io/tunnel-glass/)

A native macOS menu bar app for running multiple independent SSH tunnels. Free preview for Apple Silicon and macOS 26+. Portuguese interface.

[Descarregar a versão 0.2.1](https://github.com/BrunoBacelar/tunnel-glass/releases/download/v0.2.1/Tunnel-Glass-0.2.1-arm64.zip)

## Primeira ligação

1. Extrai o ZIP e move a aplicação para Aplicações. A versão de teste tem assinatura local e ainda não foi notarizada pela Apple. O macOS pode impedir a abertura. Também podes compilar o código abaixo.
2. Em **Novo túnel**, indica um nome e o servidor ou escolhe um alias de `~/.ssh/config`. Deixa utilizador e porta vazios para usar as definições do SSH.
3. Em **Encaminhamentos**, escolhe Local, Remoto ou SOCKS. Para aceder a uma base de dados através do servidor, por exemplo, usa a escuta local `127.0.0.1:15432` e o destino remoto `localhost:5432`.
4. Guarda e liga. Confirma a impressão digital do servidor junto do administrador antes de confiar. Para um segundo perfil escolhe outra porta local, como 25432. Podes usar várias regras no mesmo perfil.
5. Filtra por etiqueta ou texto e usa **Ligar** para iniciar o grupo visível. O painel da barra de menus permite controlar cada sessão ou todas de uma vez. Desliga o perfil antes de o editar.

## Funcionamento e privacidade

- Cada perfil executa uma instância de OpenSSH do macOS. O estado ligado indica a criação do socket de controlo SSH. A disponibilidade do serviço de destino depende da rede e das permissões do servidor.
- O editor permite escolher a chave privada, ProxyJump, compressão, encaminhamento de agente e um conjunto de opções avançadas. O OpenSSH também lê a configuração do utilizador. Remove a regra vazia se o alias já definir todos os encaminhamentos.
- Suporta pedidos interativos e o Porta-chaves do OpenSSH para frases secretas de chaves. A aplicação não guarda palavras-passe de servidores. Só deves encaminhar o agente para servidores de confiança.
- A religação usa intervalos crescentes após interrupções. Erros de autenticação ou de porta ocupada podem requerer intervenção. A atividade recente fica em memória.
- Podes fixar, duplicar, mover para o lixo, recuperar e exportar perfis. Os ficheiros JSON contêm endereços, utilizadores, opções e caminhos em texto simples. Mantém estes ficheiros privados e revê os perfis importados antes de ligar.
- A biblioteca local fica em `~/Library/Application Support/Tunnel Glass/profiles.json`. Para sincronizar, escolhe a mesma pasta privada sincronizada nos Macs. Uma biblioteca existente abre numa vista separada, sem ligação automática. A aplicação verifica alterações a cada cinco segundos enquanto não houver ligações ou edições. Evita editar em dois Macs ao mesmo tempo. O serviço de sincronização pode criar conflitos. As chaves privadas ficam em cada Mac.
- Esta pré-versão não inclui automação por AppleScript, comandos pós-ligação nem um editor para todas as diretivas SSH. A importação da interface lê o formato JSON da aplicação.

## Compilação e testes

Com Xcode e SDK de macOS 26 ou posterior, executa na raiz do projeto.

```sh
zsh build.sh
python3 -m venv .venv
.venv/bin/pip install asyncssh
.venv/bin/python Tests/run.py
swiftc Sources/Engine.swift Sources/Library.swift Sources/Shared.swift Tests/Sync.swift -o build/check
build/check
```

O teste SSH usa chaves temporárias, um servidor local e pedidos HTTP para testar ligações simultâneas, os três tipos de encaminhamento, conflitos de portas e desligamento independente. O teste de sincronização usa um ficheiro local temporário.

## Portas repetidas

A primeira sessão reserva as portas locais das suas regras ativas. Quando outro perfil pede o mesmo número, o gestor escolhe uma alternativa a partir de 10000 e destaca a porta efetiva nos detalhes. Usa esse número no cliente local. A porta guardada e o destino original mantêm-se. A seleção considera as regras locais e SOCKS da aplicação. A aplicação também verifica as portas ocupadas por outros programas em `127.0.0.1`. Regras no ficheiro SSH, outras interfaces e conflitos no servidor remoto podem causar erros. Se existir um ficheiro local de confiança em `~/Library/Application Support/Tunnel Glass/known_hosts`, a aplicação consulta-o juntamente com os ficheiros padrão do utilizador. Consulta **Atividade** se uma ligação falhar.
