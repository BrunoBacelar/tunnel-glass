# Tunnel Glass

[Site oficial](https://tunnel-glass.pages.dev/)

A native macOS menu bar app for running multiple independent SSH tunnels. Free preview for Apple Silicon and macOS 26+. Portuguese interface.

[Descarregar a versão 0.3.1](https://github.com/BrunoBacelar/tunnel-glass/releases/download/v0.3.1/Tunnel-Glass-0.3.1-arm64.zip)

## Primeira ligação

1. Extrai o ZIP e move a aplicação para Aplicações. A versão de teste tem assinatura local e ainda não foi notarizada pela Apple. O macOS pode impedir a abertura. Também podes compilar o código abaixo.
2. Em **Novo túnel**, indica um nome e o servidor ou escolhe um alias de `~/.ssh/config`. Deixa utilizador e porta vazios para usar as definições do SSH.
3. Em **Encaminhamentos**, escolhe Local, Remoto ou SOCKS. Para aceder a uma base de dados através do servidor, por exemplo, usa a escuta local `127.0.0.1:15432` e o destino remoto `localhost:5432`.
4. Guarda e liga. Confirma a impressão digital do servidor junto do administrador antes de confiar. Para um segundo perfil escolhe outra porta local, como 25432. Podes usar várias regras no mesmo perfil.
5. Filtra por etiqueta ou texto e usa **Ligar** para iniciar o grupo visível. O painel da barra de menus permite controlar cada sessão ou todas de uma vez. Desliga o perfil antes de o editar.

## Funcionamento e privacidade

- Cada perfil executa uma instância de OpenSSH do macOS. O painel distingue a sessão SSH das regras individuais. Confirma o estado de cada porta antes de usar um cliente local. A disponibilidade do serviço de destino depende da rede e das permissões do servidor.
- O editor permite escolher a chave privada, ProxyJump, compressão, encaminhamento de agente e um conjunto de opções avançadas. O OpenSSH também lê a configuração do utilizador. Remove a regra vazia se o alias já definir todos os encaminhamentos.
- Suporta pedidos interativos e o Porta-chaves do OpenSSH para frases secretas de chaves. A aplicação não guarda palavras-passe de servidores. Só deves encaminhar o agente para servidores de confiança.
- A opção de religação é independente para cada perfil. Erros de autenticação ou de identidade do servidor requerem intervenção. A atividade recente fica em memória.
- Podes fixar, duplicar, mover para o lixo, recuperar e exportar perfis. Os ficheiros JSON contêm endereços, utilizadores, opções e caminhos em texto simples. Mantém estes ficheiros privados e revê os perfis importados antes de ligar.
- A biblioteca local fica em `~/Library/Application Support/Tunnel Glass/profiles.json`. Para sincronizar, escolhe a mesma pasta privada sincronizada nos Macs. Uma biblioteca existente abre numa vista separada, sem ligação automática. A aplicação verifica alterações a cada cinco segundos enquanto não houver ligações ou edições. Evita editar em dois Macs ao mesmo tempo. O serviço de sincronização pode criar conflitos. As chaves privadas ficam em cada Mac.
- Esta pré-versão não inclui automação por AppleScript, comandos pós-ligação nem um editor para todas as diretivas SSH. A importação da interface lê o formato JSON da aplicação.

## Portas fixas e perfis em simultâneo

O Tunnel Glass nunca escolhe outro número de porta. Se A usa 5432 e B pede 5432 e 8080, B liga a 8080 e mostra 5432 **Em espera**. Quando desligas A, B ativa 5432 na mesma sessão SSH. Até lá, um cliente que abra 5432 continua a chegar ao destino de A. Depois da transferência, novas ligações usam o destino de B. Confirma o perfil que detém a porta antes de executar operações sensíveis.

- O primeiro perfil tem prioridade em caso de conflito. A reserva mantém-se durante a recuperação automática de uma sessão estabelecida. Se quiseres libertar essas portas para outro perfil, desliga o primeiro.
- Quando todas as regras estiverem ocupadas, a sessão SSH pode ficar ligada com zero portas ativas. As regras desativadas não entram na contagem. Uma regra remota que o servidor não aceite aparece como **Recusada pelo servidor** e volta a ser tentada com intervalos crescentes.
- A gestão individual aplica-se às regras explícitas do editor. Para regras herdadas de `~/.ssh/config`, o OpenSSH pode recusar o conjunto e exigir uma nova tentativa. Se precisares de gerir essas regras individualmente, configura-as no editor sem as duplicar no ficheiro SSH.
- O ficheiro opcional `~/Library/Application Support/Tunnel Glass/known_hosts` complementa os ficheiros de confiança do utilizador.

## Recuperação da ligação

O gestor acompanha mudanças de rede e a saída do repouso. Verifica respostas SSH em cada sessão e antecipa as tentativas pendentes. Não desliga automaticamente todos os perfis quando muda a interface. A rede pode continuar a servir destinos locais.

Por defeito, o OpenSSH envia uma verificação após cinco segundos sem dados do servidor. Depois de uma mudança de rede, da saída do repouso ou de um silêncio inesperado, o gestor pede uma resposta ao servidor pela ligação SSH existente. Para isso, tenta abrir um canal para a porta 1 do próprio servidor, que normalmente recusa. Sem resposta em oito segundos, reinicia a sessão. Uma nova mudança de rede prolonga a verificação até 16 segundos no total. Enquanto espera, o gestor abre e fecha uma ligação TCP ao servidor, sem enviar dados. Se o servidor a aceitar e o endereço de rede da sessão já não existir, reinicia a sessão de imediato. Se o endereço ainda existir, a sessão tem pelo menos mais três segundos para responder. Uma falha breve na mesma rede não obriga a reiniciar. Um `ServerAliveCountMax` superior a 3 alarga este prazo e `ServerAliveInterval=0` desativa-o. O gestor observa mensagens de diagnóstico do OpenSSH do macOS para confirmar tráfego e encaminhamentos remotos. Não guarda o conteúdo dos pacotes. A verificação SSH não garante que o serviço de destino esteja a responder.

Com a religação ativa, as tentativas usam intervalos de 2 a 64 segundos com uma pequena variação entre perfis. Após 30 segundos de estabilidade, o intervalo volta ao mínimo na próxima falha. O prazo inicial é de 45 segundos, ou mais se o perfil definir um `ConnectTimeout` longo, excluindo o tempo de espera por uma resposta na janela de autenticação. Se a rede mudar durante a ligação, restam no máximo 15 segundos a essa tentativa. Um corte pode terminar as ligações TCP dos clientes. A aplicação recupera o túnel, mas o cliente pode precisar de abrir uma nova ligação.

## Compilação e testes

Com Xcode, SDK do macOS 26 ou posterior e Python 3, executa na raiz do projeto.

```sh
zsh build.sh
python3 -m venv .venv
.venv/bin/pip install asyncssh
PYTHON=.venv/bin/python zsh Tests/all.sh --ask
```

Os grupos de testes são independentes e correm em paralelo, em cerca de um minuto. O argumento opcional `--ask` abre brevemente uma janela de teste de autenticação. Não introduzas dados. Os testes usam chaves temporárias, um servidor SSH local, tráfego HTTP e um proxy TCP para simular cortes e perdas silenciosas. Injetam eventos de mudança de rede e de saída do repouso, sem desativar interfaces físicas. Incluem conflitos de portas, cancelamento, autenticação recusada, encerramento dos processos auxiliares, sincronização por ficheiro e 50 reinícios consecutivos.
