# ChronoCoop Online

Mod cooperativo online para Chrono Trigger (SNES) usando duas instâncias independentes do Mesen 2. Cada jogador controla sua própria tela; a comunicação passa por um servidor WebSocket.

## Arquivos

- `ChronoCoop.pyw` — abre o launcher.
- `launcher_gui.py` — interface Criar sala / Entrar com código.
- `launcher_core.py` — prepara o script Lua de cada jogador.
- `ct_coop.lua` — lógica do mod no Mesen.
- `online_bridge.py` — transporte entre os arquivos locais do Lua e o servidor.
- `online_server.py` — servidor de salas WebSocket.
- `requirements.txt` e `render.yaml` — dependência e configuração de publicação no Render.
- `install.bat` e `run.bat` — instalação e abertura no Windows.

## Publicar o servidor

1. Crie um repositório no GitHub e envie o conteúdo desta pasta para a raiz dele.
2. No Render, escolha **New → Blueprint** e conecte esse repositório.
3. O Render encontra `render.yaml` e publica o serviço `chronocoop-relay`.
4. Copie o domínio HTTPS gerado pelo Render e troque `https://` por `wss://`.
5. Esse endereço WSS será configurado no launcher de cada jogador.

O servidor não recebe a ROM nem os arquivos de save. Ele apenas encaminha as mensagens da sala entre os dois clientes.

## Requisitos em cada computador

- Windows 10/11.
- Python 3.11 ou superior, com Tcl/Tk instalado.
- Mesen 2.
- Uma cópia local compatível de Chrono Trigger US 1.0 (`.sfc` ou `.smc`). A ROM não é distribuída neste repositório.
- Internet.

Execute `install.bat` uma vez. Depois, abra `run.bat`.

Na engrenagem do launcher, configure:

- **Mesen:** caminho de `Mesen.exe`.
- **ROM do Chrono Trigger:** caminho da ROM local daquele computador.
- **Servidor:** endereço `wss://...` obtido no Render.

Um jogador clica em **Criar sala** e envia o código ao outro. O segundo clica em **Entrar com código**. O Mesen só abre depois que os dois confirmam a entrada.

## Como a partida começa (modo Assistir)

As duas instâncias abrem a ROM e mostram o menu normal de Chrono Trigger. Nos primeiros ~2 segundos ninguém aperta nada: o P1 grava o estado inicial e o P2 o carrega (a janela do P1 fica parada até o P2 confirmar). Depois, **o P2 assiste a tela do P1**: os botões do P1 são reproduzidos na janela do P2 (o P1 pode usar Novo Jogo ou Continuar).

Quando o jogo chega a um campo controlável com um segundo personagem na party (por exemplo, a Marle entrando), o coop liga sozinho nas duas janelas e cada jogador passa a controlar o próprio personagem. A partir daí valem os sistemas de coop (portão de saída, batalha em dupla, chat etc.).

Como o P2 recebe a memória do P1, o save do P2 não é usado e **não é sobrescrito**: o P2 joga com uma cópia da ROM chamada `ChronoCoop_P2` (o Mesen guarda o `.srm` com esse nome). Para desligar o modo Assistir, use `COOP_SPECTATE = false` no cabeçalho gerado pelo launcher (`spectate: false` na configuração).

**Limites:** o modo Assistir depende de os dois emuladores terem a mesma ROM e a mesma versão do Mesen. Se a rede oscilar muito, a janela do P2 pode travar por instantes esperando o P1. O progresso da história não é sincronizado depois que o coop começa.

## Dados locais

As configurações de Mesen, ROM e servidor são salvas no perfil do usuário (`%APPDATA%\ChronoCoop\coop_config.json` no Windows), fora da pasta do projeto. Assim, o salvamento funciona mesmo quando o launcher está em uma pasta sem permissão de escrita e não é enviado ao GitHub. A pasta `coop_run/` é criada localmente durante a partida e ignorada pelo Git. Não envie ROMs, saves ou savestates para o repositório.

## Testar no mesmo computador (duas janelas do launcher)

Abra `run.bat` duas vezes. Em uma janela clique em **Criar sala**; na outra, **Entrar com código**. Cada janela usa a própria pasta de execução (`coop_run/p1` e `coop_run/p2`), então elas não dividem arquivos de sinal. Isso simula dois computadores, inclusive a ida e volta pelo servidor. O Mesen precisa permitir mais de uma instância.

## Testar com outra pessoa

Cada um precisa de Python, `install.bat`, Mesen, a mesma ROM (Chrono Trigger US 1.0) e o mesmo endereço `wss://` do servidor. Não precisa copiar saves: o P2 começa assistindo o P1 (veja acima). O plano gratuito do Render dorme quando fica parado: a primeira conexão pode levar cerca de 1 minuto.

## Diagnóstico

Se algo não abrir, veja `coop_run/p1/online_bridge.log` e `coop_run/p2/online_bridge.log`.
