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

## Início do jogo e saves

As duas instâncias iniciam a ROM normalmente, exibindo a tela inicial de Chrono Trigger. O launcher **não carrega nem transfere `coop_start.state`** e não injeta um save inicial automático.

Cada jogador escolhe no próprio jogo **Novo Jogo** ou **Continuar**. Os saves normais do jogo (`.srm`) permanecem locais e não são enviados pelo servidor. Os savestates temporários usados pela mecânica de batalha conjunta continuam sendo trocados durante a partida; eles não são um ponto de partida salvo no repositório.

**Limite importante da versão atual:** a sincronização cooperativa só é ativada quando cada instância chega a um campo controlável com pelo menos dois personagens na party. A versão atual não sincroniza automaticamente o progresso da história, escolhas ou cutscenes. Para testar juntos, os dois jogadores precisam chegar a um estado de história equivalente e usar versões/saves compatíveis. O mod sincroniza os sistemas cooperativos já implementados depois desse ponto.

## Dados locais

As configurações de Mesen, ROM e servidor são salvas no perfil do usuário (`%APPDATA%\ChronoCoop\coop_config.json` no Windows), fora da pasta do projeto. Assim, o salvamento funciona mesmo quando o launcher está em uma pasta sem permissão de escrita e não é enviado ao GitHub. A pasta `coop_run/` é criada localmente durante a partida e ignorada pelo Git. Não envie ROMs, saves ou savestates para o repositório.

## Testar no mesmo computador (duas janelas do launcher)

Abra `run.bat` duas vezes. Em uma janela clique em **Criar sala**; na outra, **Entrar com código**. Cada janela usa a própria pasta de execução (`coop_run/p1` e `coop_run/p2`), então elas não dividem arquivos de sinal. Isso simula dois computadores, inclusive a ida e volta pelo servidor. O Mesen precisa permitir mais de uma instância.

## Testar com outra pessoa

Cada um precisa de Python, `install.bat`, Mesen, a mesma ROM (Chrono Trigger US 1.0) e o mesmo endereço `wss://` do servidor. Para começar do mesmo ponto da história, um dos dois pode copiar o save de bateria (`.srm`, na pasta `Saves` do Mesen, com o mesmo nome da ROM) para o outro e escolher **Continuar** no jogo. O plano gratuito do Render dorme quando fica parado: a primeira conexão pode levar cerca de 1 minuto.

## Diagnóstico

Se algo não abrir, veja `coop_run/p1/online_bridge.log` e `coop_run/p2/online_bridge.log`.
