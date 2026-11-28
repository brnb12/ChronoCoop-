-- ct_coop.lua : coop de Chrono Trigger (prototipo de exploracao) para o Mesen 2
-- Chrono Trigger US 1.0. Enderecos tirados do ChronoRET
-- (asm/include/ram_engine.inc); o DP do campo e $0100.
--
-- Cada instancia controla o lider da propria party. A posicao/animacao do
-- lider e gravada num arquivo; a outra instancia le esse arquivo e escreve
-- os dados no objeto do membro 2 da party dela.
--
-- v14: ASSISTIR. Do boot ate o jogo detectar o 2o personagem o P2 so assiste a tela do P1
--     (savestate inicial + reproducao dos botoes). Depois cada um joga por conta propria.
-- v13: CHAT DE JOGATINA. End abre e recolhe o painel; mensagens sem rotulos de jogador.
--     O chat usa arquivos proprios no mesmo canal de troca do coop e nao altera a ROM.
-- v12: PORTAO REFEITO. (1) "L+R: IR AGORA" saiu: o botao B do menu cancela a saida e o jogador
--     volta so para o mapa onde estava. (2) So vao juntos os jogadores que pediram a MESMA saida
--     (mesmo destino); se o outro pedir uma saida diferente, o menu abre para os dois e ninguem
--     troca de cenario ate um dos dois voltar (B) ou os dois irem para o mesmo destino.
--     (3) O mapa-mundi (bank $C2) agora tem portao tambem: apertar A numa entrada (casa/cidade)
--     abre o mesmo menu (gancho em C2Scene_MainLoop, $C2:23D3).
-- v11: PORTAO DE SAIDA. Para sair de um cenario do campo (saida de tile ou warp de evento) o jogador
--     espera o outro: a tela escurece, o jogo fica parado e aparece o menu "AGUARDANDO JOGADOR n" (relogio
--     que volta no tempo, personagem de cada jogador e o que o outro esta fazendo). Quando o outro tambem
--     pede uma saida, os dois vao juntos. Fica ligado por padrao (COOP_GATE = false no cabecalho desliga).
--     (v11 tinha o escape L+R; no v12 ele virou o botao B do menu.)
-- v10: BATALHA EM DUPLA: cada jogador controla SO o proprio personagem. O dono do menu e
--     decidido pelo personagem que esta NA TELA (roster), Esq/Dir nao entrega mais o menu
--     ao parceiro, e o parceiro puxa o menu dele com Esq/Dir quando o personagem dele esta pronto.
-- v9: BATALHA SOLO SEM DUPLICATA. O esconder-parceiro (v6) voltou a ficar LIGADO:
--     o "ninguem ataca" que levou a desliga-lo era so o clone esperando o menu dele.
--     Agora o parceiro e devolvido quando o campo volta ($C0:18AB), nao no meio da saida.
--     (Linhas de diagnostico e no_battle.flag removidas.)
-- v7: (2) MAPA-MUNDI: quem entrou primeiro no mapa e a referencia e nao "pula" quando o
--     outro chega; so quem chegou depois ajusta nuvem/passaros (ver worldHost).
-- v6: (1) BATALHA SOLO SEM DUPLICATA: quando a batalha e solo, o membro 2 da party
--     e o personagem do OUTRO jogador (que esta longe, explorando). Antes ele entrava
--     na luta como uma copia. Agora, so durante a batalha solo, os slots 2 e 3 da
--     party ficam vazios ($FF) e sao devolvidos em $C1:0006, antes do campo voltar.
--     (2) PASSAROS SINCRONIZADOS no mapa-mundi: o P1 publica as tarefas de script
--     animadas (state_w_p1_birds.txt) e o P2 copia o registro delas quando divergem.
-- v5: BATALHA HIBRIDA + NUVEM SINCRONIZADA.
--   * Batalha: quando um inimigo encosta num jogador, a batalha comeca na
--     janela dele. Se o outro jogador esta PERTO (mesmo mapa, ate COOP_NEAR_TILES
--     tiles, padrao 5), as duas janelas entram na MESMA batalha: quem iniciou
--     grava um savestate no instante exato do inicio da batalha ($C1:0000), a
--     outra janela carrega esse estado e as duas rodam em passo travado
--     (lockstep): cada frame as duas recebem os mesmos botoes. O menu de cada
--     personagem e controlado so pelo dono dele (slot 1 = quem iniciou, slot 2
--     = o parceiro). Se o outro esta LONGE / em outro mapa / ocupado, a batalha
--     e solo e a outra janela continua explorando livremente.
--   * Mapa-mundi: a nuvem (BG3) deriva sozinha, entao cada janela tinha a nuvem
--     em um lugar do cenario. Agora o P2 adota o deslocamento BG3-BG1 e as fases
--     da deriva/onda do P1 (ver syncClouds).
-- v4: MAPA-MUNDI. Na cena do mapa-mundi (Loc_Id >= $01F0, codigo do bank $C2)
-- cada janela publica a posicao/direcao/animacao do proprio lider
-- (state_w_*.txt) e a outra janela mostra esse personagem no lugar do membro
-- 2 da party (tarefa C2Scene_MemberTask, slot 1). Posicao e quadro de
-- animacao sao trocados dentro de C2Scene_SprAdd ($C2:0B53), na hora do
-- desenho (metodo fantoche, sem mexer na IA do membro). A camera de
-- cada janela continua seguindo o proprio lider (camera independente).
-- v3: o membro 2 e escrito DENTRO de Obj_CalcScreenPos ($C0:AB45), logo antes
-- do jogo desenhar (acaba com o tremor/olhar), e escondido quando o outro
-- jogador nao esta no mesmo mapa. Camada de desenho (prioridade) e NPCs
-- (posicoes do P1) tambem sao sincronizados.
-- O launcher inicia a ROM normalmente, na tela inicial. O coop so comeca a
-- sincronizar quando o jogo chega a um campo controlavel com dois personagens.
-- Cada jogador usa seu proprio save normal do jogo; nenhum savestate e enviado.
--
-- Variaveis definidas pelo launcher:
--   COOP_ROLE  "p1" / "p2"
--   COOP_DIR   pasta de trabalho (state_*.txt)
--   COOP_NEAR_TILES  (opcional) ate quantos tiles conta como "perto" (padrao 5)
--   COOP_JOINT       (opcional) false = desliga a batalha em dupla (sempre solo)
--   COOP_GATE        (opcional) false = desliga o portao de saida (cada um sai quando quiser)

-- Constantes agrupadas numa tabela unica: o Lua limita a 200 variaveis locais por arquivo.
local K = {}
K.ROLE  = COOP_ROLE or "p1"
K.PEER  = (K.ROLE == "p1") and "p2" or "p1"
K.DIR   = COOP_DIR or "."
K.NEAR_TILES = tonumber(COOP_NEAR_TILES) or 5   -- "perto" = ate N tiles (16 px cada)
K.JOINT_ON   = (COOP_JOINT ~= false)           -- false = nunca faz batalha em dupla

K.MEM = emu.memType.snesWorkRam or emu.memType.workRam -- WRAM, 0 = $7E0000
K.IO_OK = (io ~= nil and io.open ~= nil)
K.NPC_SYNC = true   -- false = nao sincroniza NPCs (P2 segue as posicoes do P1)

-- Chat independente da ROM: cada jogador escreve somente no proprio arquivo.
-- A interface fica recolhida durante a jogatina e nao toma botoes do controle.
local Chat = {
  open = false, input = "", keys = {}, sequence = 0, ownLog = {}, items = {},
  nextRead = 0, toast = nil, toastUntil = 0, peerSeen = 0, initialized = false,
  FROZEN = { up = false, down = false, left = false, right = false, a = false, b = false,
             x = false, y = false, start = false, select = false }
}


local A = {
  LOC_ID       = 0x0100, -- Loc_Id (16 bits). >= 0x01F0 = nao e campo
  SCENE_FLAGS  = 0x0117, -- Field_SceneFlags, bit 0 = batalha pedida
  CONTROL      = 0x011F, -- Field_ControlEnabled: 0 em cutscene/batalha
  CACHE        = 0x0194, -- Party_MembersCache: copia da party tirada no load;
                         -- o jogo so a atualiza depois de uma ida ao menu
  SLOT_LEADER  = 0x0197, -- Party_ObjSlot (membro 1); >= 0x80 = nenhum
  SLOT_MEMBER2 = 0x0199, -- Party_ObjSlot1 (membro 2)
  PARTY        = 0x2980, -- Party_Members (3 bytes, id de cada personagem)
  -- tabelas de objetos, indexadas pelo offset do slot (objeto x 2)
  POS_X  = 0x1800, -- 16 bits
  POS_Y  = 0x1880, -- 16 bits
  FACING = 0x1600,
  TIMER  = 0x1601,
  ROW    = 0x1680,
  COL    = 0x1681,
  MODE   = 0x1780,
  PRIO_LO = 0x0C00, -- Obj_PrioLow: bits de prioridade OAM (atras/na frente do cenario)
  PRIO_HI = 0x0C01, -- Obj_PrioHigh
  GFX_BANK = 0x1200, -- Obj_GfxBank (identifica o sprite do objeto)
  GFX_OFS  = 0x1280, -- Obj_GfxOfs (16 bits)
  SCR_X  = 0x0A00, -- Obj_ScreenX (16 bits)
  SCR_Y  = 0x0A80, -- Obj_ScreenY (16 bits)
  OBJ_CUR   = 0x016D, -- Obj_Cur (dp $6D): objeto sendo processado
  CHR_SLOTS = 0x018D, -- Chr_ObjSlot: 7 bytes, slot de cada personagem jogavel
}

K.HOOK_CALC_START = 0xC0AB45 -- Obj_CalcScreenPos (entrada)
K.HOOK_CALC_END   = 0xC0ABA1 -- Obj_CalcScreenPos (RTS)
K.HOOK_BATTLE_ENTER = 0xC10000 -- EngCall_BattleMain: TODA batalha do campo passa aqui
K.HOOK_BATTLE_EXIT  = 0xC10006 -- BattleSys_ExitVec: fim da batalha
K.HOOK_BATTLE_BACK  = 0xC018AB -- DefaultHandler, logo depois do JSL EngCall_BattleMain ($C0:18A7):
                                   -- a batalha acabou de vez e o campo vai ser refeito
K.BM_ACTIVE_PC = 0x95D5        -- BattleMenu_ActivePc: slot do PC cujo menu esta aberto (negativo = nenhum)
A.BM_ROSTER     = 0xA6D9        -- BattleMenu_Roster (3 B): entrada i = slot i se o PC i espera comando, negativo = nao
A.BM_ROSTER_IDX = 0xA6DD        -- BattleMenu_RosterIdx: entrada do roster cujo menu esta NA TELA
A.BM_SUBMENU    = 0x95DB        -- BattleMenu_Submenu: 0 principal, 1 tecnicas, 2 itens
A.BM_TARGETSEL  = 0x9609        -- BattleMenu_TargetSelect: != 0 enquanto escolhe alvo

local function u8(a)  return emu.read(a, K.MEM) end
local function u16(a) return emu.readWord(a, K.MEM) end
local function w8(a, v)  emu.write(a, v % 0x100, K.MEM) end
local function w16(a, v) emu.writeWord(a, v % 0x10000, K.MEM) end

local function text(y, s)
  emu.drawString(2, y + 8, s, 0xFFFFFF, 0xFF000000) -- +8: o Mesen corta o topo (overscan)
end

-- Portao de saida (v11). So o estado fica aqui em cima; as funcoes estao antes do onFrame.
local G = {
  ON    = (COOP_GATE ~= false),
  DEST  = 0x0112,   -- Loc_DestId (dp $12): destino do warp pedido
  FADE  = 0x0119,   -- Fade_Brightness (dp $19): 15 = claro, 0 = escuro
  HOOK  = 0xC00C76, -- Field_SceneChangeTick (roda todo frame do campo)
  id = 0,           -- numero da ultima saida que EU pedi
  on = false,       -- ha uma saida pedida (Field_SceneFlags bit 7)
  go = false,       -- liberado para ir
  dest = 0, t0 = 0,
  peer = nil, peerTick = -1, peerAt = 0,
  world = false,    -- a saida pedida e uma entrada do mapa-mundi (bank $C2)
  wHit = false, wDest = 0, wOff = 0, wBright = 15, fired = false,
  canBack = true,   -- B volta ao mapa (false = cutscene: nao ha como voltar, B vira "ir agora")
  ctrlOkAt = -1000, -- ultimo frame com o controle livre no campo
  pad = nil, bReady = false, needRelease = false,
  HOOK_WORLD = 0xC223D3, -- C2Scene_MainLoop: logo antes de ler C2Scene_Mode
  FROZEN = { up = false, down = false, left = false, right = false, a = false, b = false,
             x = false, y = false, start = false, select = false },
  NAMES = { [0] = "CRONO", [1] = "MARLE", [2] = "LUCCA", [3] = "ROBO", [4] = "FROG", [5] = "AYLA", [6] = "MAGUS" },
}

local function readObj(off)
  return {
    x = u16(A.POS_X + off), y = u16(A.POS_Y + off),
    facing = u8(A.FACING + off), row = u8(A.ROW + off), col = u8(A.COL + off),
    timer = u8(A.TIMER + off), mode = u8(A.MODE + off),
    plo = u8(A.PRIO_LO + off), phi = u8(A.PRIO_HI + off),
  }
end

local function writeObj(off, d)
  w16(A.POS_X + off, d.x)
  w16(A.POS_Y + off, d.y)
  w8(A.FACING + off, d.facing)
  w8(A.ROW + off, d.row)
  w8(A.COL + off, d.col)
  w8(A.TIMER + off, d.timer)
  w8(A.MODE + off, d.mode)
  w8(A.PRIO_LO + off, d.plo)
  w8(A.PRIO_HI + off, d.phi)
end

local function writeMine(t)
  local f = io.open(K.DIR .. "/state_" .. K.ROLE .. ".txt", "w")
  if not f then return end
  f:write(string.format("%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|END",
    t.seq, t.loc, t.x, t.y, t.facing, t.row, t.col, t.timer,
    t.mode, t.ctrl, t.leader, t.m2, t.plo, t.phi, t.host or 0, t.busy or 0))
  f:close()
end

local function readPeer()
  local f = io.open(K.DIR .. "/state_" .. K.PEER .. ".txt", "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  if not line or line:sub(-4) ~= "|END" then return nil end -- leitura incompleta
  local v = {}
  for n in line:gmatch("(%-?%d+)|") do v[#v + 1] = tonumber(n) end
  if #v < 14 then return nil end
  return { seq = v[1], loc = v[2], x = v[3], y = v[4], facing = v[5],
           row = v[6], col = v[7], timer = v[8], mode = v[9],
           ctrl = v[10], leader = v[11], m2 = v[12], plo = v[13], phi = v[14],
           host = v[15] or 0, busy = v[16] or 0 }
end

-- ------------------------------------------------------- NPCs (P1 -> P2)
local function charSlotSet()
  local skip = {}
  for i = 0, 6 do
    local sl = u8(A.CHR_SLOTS + i)
    if sl < 0x80 then skip[sl] = true end
  end
  return skip
end

local function publishNpcs(loc, n)
  local skip = charSlotSet()
  local parts = {}
  for off = 0, 0x7E, 2 do
    if not skip[off] then
      local gb = u8(A.GFX_BANK + off)
      if gb ~= 0 then
        parts[#parts + 1] = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d",
          off, gb, u16(A.GFX_OFS + off), u16(A.POS_X + off), u16(A.POS_Y + off),
          u8(A.FACING + off), u8(A.ROW + off), u8(A.COL + off), u8(A.TIMER + off),
          u8(A.MODE + off), u8(A.PRIO_LO + off), u8(A.PRIO_HI + off))
      end
    end
  end
  local f = io.open(K.DIR .. "/state_" .. K.ROLE .. "_npc.txt", "w")
  if not f then return end
  f:write(string.format("%d|%d|", n, loc) .. table.concat(parts, ";") .. "|END")
  f:close()
end

local function readNpcs(role)
  local f = io.open(K.DIR .. "/state_" .. role .. "_npc.txt", "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  if not line or line:sub(-4) ~= "|END" then return nil end
  local _, locs, body = line:match("^(%-?%d+)|(%-?%d+)|(.*)|END$")
  if not body then return nil end
  local t = { loc = tonumber(locs), objs = {}, count = 0 }
  for rec in body:gmatch("[^;]+") do
    local v = {}
    for n in rec:gmatch("%-?%d+") do v[#v + 1] = tonumber(n) end
    if #v >= 12 then
      t.objs[v[1]] = { gb = v[2], go = v[3], x = v[4], y = v[5], facing = v[6],
                       row = v[7], col = v[8], timer = v[9], mode = v[10],
                       plo = v[11], phi = v[12] }
      t.count = t.count + 1
    end
  end
  return t
end

-- so aplica se o objeto tem o mesmo sprite nos dois mundos
local function npcMatches(off, d, skip)
  return (not skip[off]) and u8(A.GFX_BANK + off) == d.gb
         and u16(A.GFX_OFS + off) == d.go
end

-- O jogo inicia pela ROM, na tela inicial. O loop de cooperacao aguarda
-- o primeiro campo jogavel com dois membros na party antes de trocar estados.
local coopStarted, coopStartedAt = false, 0

-- ------------------------------------------------- menu automatico (so o P2)
local press = nil                       -- "x" / "b" durante o inputPolled
local autoPhase, autoTimer, autoTries = 0, 0, 0
K.MAX_TRIES = 3

local function autoReset() autoPhase, autoTimer, press = 0, 0, nil end

-- avanca a sequencia: espera -> X (abre) -> espera -> B (fecha) -> espera
local function autoStep(canStart)
  if autoTries >= K.MAX_TRIES then press = nil; return end
  if autoPhase == 0 then
    if not canStart then autoTimer = 0; return end
    autoTimer = autoTimer + 1
    if autoTimer > 30 then autoPhase, autoTimer = 1, 0 end
    return
  end
  autoTimer = autoTimer + 1
  if autoPhase == 1 then
    press = "x"
    if autoTimer > 6 then autoPhase, autoTimer, press = 2, 0, nil end
  elseif autoPhase == 2 then
    if autoTimer > 80 then autoPhase, autoTimer = 3, 0 end
  elseif autoPhase == 3 then
    press = "b"
    if autoTimer > 6 then autoPhase, autoTimer, press = 4, 0, nil end
  elseif autoPhase == 4 then
    if autoTimer > 80 then autoPhase, autoTimer, autoTries = 0, 0, autoTries + 1 end
  end
end

local lockPoll = nil   -- definida na secao da batalha em dupla (devolve true se tratou o poll)
local specPoll = nil   -- definida na secao ASSISTIR (devolve true se tratou o poll)
local function onInputPolled()
  if specPoll and specPoll() then return end   -- antes do coop: P2 assiste o P1
  if not coopStarted then return end
  G.capture()                             -- guarda os botoes de verdade (antes de congelar)
  if Chat.pollInput then Chat.pollInput() end
  if Chat.open then G.pad = G.FROZEN end -- enquanto digita, o B nao cancela o portao por acidente
  if lockPoll and lockPoll() then return end
  if Chat.open then
    pcall(emu.setInput, Chat.FROZEN, 0, 0) -- o teclado do chat nao vira comando do jogo
    return
  end
  if (G.on and not G.go) or G.needRelease then  -- esperando na saida (ou soltando os botoes depois de voltar): o boneco nao anda
    pcall(emu.setInput, G.FROZEN, 0, 0)
    return
  end
  if press then
    pcall(emu.setInput, { [press] = true }, 0, 0)
  end
end

-- --------------------------------------------- ganchos antes de desenhar
-- Obj_CalcScreenPos converte posicao do mapa em posicao de tela, objeto a
-- objeto, um pouco antes do OAM ser montado. Escrever aqui (e nao no fim do
-- frame) impede o jogo de mostrar o membro 2 com a IA de seguidor dele.
local applyPeer, hideM2, npcApply, npcSkip = nil, false, nil, nil

-- ------------------------------------------------------------ MAPA-MUNDI
-- Enderecos tirados do ChronoRET (asm/include/ram_menu.inc, bank $C2).
-- A cena roda com DP=$0000, entao endereco de DP = endereco de WRAM.
--
-- Metodo "fantoche": o membro 2 da party continua com a IA dele, mas na hora
-- exata em que o jogo vai desenhar (entrada de C2Scene_SprAdd) trocamos a
-- posicao e o QUADRO de animacao pelos do lider do outro jogador. Depois do
-- desenho a posicao propria volta, entao a IA nunca briga com a gente.
local W = {
  MODE   = 0x027C, -- C2Scene_Mode (1 = andando livre)
  CUR    = 0x004E, -- C2Scene_TaskCur (16 bits): registro da tarefa em execucao
  BG2H   = 0x0022, -- C2Scene_Bg2HScroll (16 bits)
  BG2V   = 0x0028, -- C2Scene_Bg2VScroll (16 bits)
  TASKS  = 0x0B30, -- C2Scene_TaskRecords: 64 registros de 0x40 bytes
  TSIZE  = 0x40,
  TCOUNT = 64,
  H_LEADER = 0x3404, -- C2Scene_LeaderTask  ($C2:3404): handler do lider
  H_MEMBER = 0x3AE2, -- C2Scene_MemberTask  ($C2:3AE2): handler dos outros membros
  SPRX = 0x14, SPRY = 0x18, SLOT = 0x24, -- campos do registro da tarefa
  FRAMEPTR = 0x0055, -- C2Scene_SprFramePtr (24 bits): quadro que o SprAdd vai desenhar
  IDLE   = 0x02B1, -- C2Scene_IdleFrames[0]: frames do lider sem andar. >= $F0 = o lider
                   -- esta na animacao de "parado" ($A2), que usa tiles extras que
                   -- so existem na folha do lider (o membro 2 nao os tem)
}
K.IDLE_AT = 0xF0
-- nuvem do mapa-mundi: BG3 (C2Scene_TaskBg3Drift & cia). Enderecos do ChronoRET.
W.BG1H, W.BG1V = 0x0020, 0x0026   -- C2Scene_Bg1HScroll / Bg1VScroll (o terreno)
W.BG3H, W.BG3V = 0x0024, 0x002A   -- C2Scene_Bg3HScroll / Bg3VScroll (a nuvem)
W.PENDX, W.PENDY = 0x1BF1, 0x1BF3 -- C2Scene_Unk1BF1/1BF3: ultimo passo do lider (a tarefa da
                                  -- nuvem soma isso no BG3 e zera)
W.VAR22 = 0x22                    -- C2Scene_EffectTask.Var22: contador de quadros / fase da onda

-- ----------------------------------------------- animacao de "parado" (ROM)
-- O lider usa a animacao $A2 quando fica parado; o membro do slot 1 usa a $A3
-- (C2Scene_AnimIdle / C2Scene_AnimIdle1). Sao scripts com os MESMOS quadros, so
-- que cada um aponta para os tiles do proprio slot. Lemos os dois scripts da ROM
-- ($C3:E000 = tabela de ponteiros) e montamos uma tabela quadro-do-lider ->
-- quadro-do-membro-1. Assim o boneco do outro jogador faz a animacao de verdade.
K.ROMMEM = emu.memType.snesMemory
K.ANIM_TABLE = 0xC3E000
local ANIM_IDLE_LEADER, ANIM_IDLE_SLOT1 = 0xA2, 0xA3

local function rom8(a)  return emu.read(a, K.ROMMEM) end
local function rom16(a) return rom8(a) + rom8(a + 1) * 256 end

-- ops da animacao: 0-2 = 2 bytes, 3 (volta) / 7 (fim) param, 4 mostra quadro (4 bytes),
-- 5 espera (2 bytes), 6 sobe tiles para a VRAM (8 bytes)
local function parseAnim(n)
  local base = 0xC30000 + rom16(K.ANIM_TABLE + n * 2)
  local frames, vram = {}, {}
  local pc = 0
  for _ = 1, 200 do
    local a = base + pc
    local op = rom8(a)
    if op == 4 then
      frames[#frames + 1] = rom16(a + 1)
      pc = pc + 4
    elseif op == 5 or op <= 2 then
      pc = pc + 2
    elseif op == 6 then
      vram[#vram + 1] = string.format("%02X:%04X->%04X(%04X)",
        rom8(a + 1), rom16(a + 2), rom16(a + 4), rom16(a + 6))
      pc = pc + 8
    else
      break
    end
  end
  return frames, vram
end

local idleMap, idleMapInfo = nil, "nao montado"
local function buildIdleMap()
  local ok, err = pcall(function()
    local f2, v2 = parseAnim(ANIM_IDLE_LEADER)
    local f3, v3 = parseAnim(ANIM_IDLE_SLOT1)
    emu.log(string.format("coop idle: lider $A2 %d quadros, vram {%s}", #f2, table.concat(v2, " ")))
    emu.log(string.format("coop idle: slot1 $A3 %d quadros, vram {%s}", #f3, table.concat(v3, " ")))
    local lst2, lst3 = {}, {}
    for i = 1, #f2 do lst2[i] = string.format("%04X", f2[i]) end
    for i = 1, #f3 do lst3[i] = string.format("%04X", f3[i]) end
    emu.log("coop idle: quadros $A2 " .. table.concat(lst2, ","))
    emu.log("coop idle: quadros $A3 " .. table.concat(lst3, ","))
    if #f2 == 0 or #f2 ~= #f3 then
      idleMapInfo = string.format("scripts diferentes (%d x %d)", #f2, #f3)
      return
    end
    local m = {}
    for i = 1, #f2 do if m[f2[i]] == nil then m[f2[i]] = f3[i] end end
    idleMap = m
    idleMapInfo = string.format("ok (%d quadros)", #f2)
  end)
  if not ok then idleMapInfo = "erro: " .. tostring(err) end
end
K.HOOK_SPRADD = 0xC20B53 -- C2Scene_SprAdd (entrada)

local wApply, wHide = nil, nil          -- ordens para o gancho do SprAdd
local wSaved = nil                      -- posicao propria do membro, devolvida no fim do frame
local wLeadRec = nil                    -- registro do meu lider
local wLeadFp, wLeadFb = 0, 0           -- quadro que o meu lider desenhou por ultimo
local wDispX, wDispY = nil, nil         -- posicao suavizada do outro jogador
local wSeq, wPeerSeq, wPeerAt, wPeer = 0, -1, 0, nil
local wGoodFp, wGoodFb = 0, 0               -- ultimo quadro do outro lider fora da animacao de "parado"
local wLogged = false

-- acha o registro do lider e o do membro do slot 1 (Party_Members[1])
local function findWorldTasks()
  local lead, m1
  for i = 0, W.TCOUNT - 1 do
    local rec = W.TASKS + i * W.TSIZE
    local h = u16(rec)
    if h == W.H_LEADER then
      if not lead then lead = rec end
    elseif h == W.H_MEMBER then
      if (not m1) and u8(rec + W.SLOT) == 1 then m1 = rec end
    end
  end
  return lead, m1
end

local function dumpHandlers()
  local t = {}
  for i = 0, W.TCOUNT - 1 do
    local h = u16(W.TASKS + i * W.TSIZE)
    if h ~= 0 and #t < 10 then t[#t + 1] = string.format("%04X", h) end
  end
  return table.concat(t, " ")
end

local function writeWorldState(t)
  local f = io.open(K.DIR .. "/state_w_" .. K.ROLE .. ".txt", "w")
  if not f then return end
  f:write(string.format("%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|END",
    t.seq, t.loc, t.x, t.y, t.fp, t.fb, t.leader, t.m2, t.mode, t.idle or 0,
    t.dh or 0, t.dv or 0, t.drift or -1, t.wave or -1, t.enter or 0))
  f:close()
end

local function readWorldPeer()
  local f = io.open(K.DIR .. "/state_w_" .. K.PEER .. ".txt", "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  if not line or line:sub(-4) ~= "|END" then return nil end
  local v = {}
  for n in line:gmatch("(%-?%d+)|") do v[#v + 1] = tonumber(n) end
  if #v < 9 then return nil end
  return { seq = v[1], loc = v[2], x = v[3], y = v[4], fp = v[5], fb = v[6],
           leader = v[7], m2 = v[8], mode = v[9], idle = v[10] or 0,
           dh = v[11], dv = v[12], drift = v[13], wave = v[14], enter = v[15] or 0 }
end

-- v7: QUEM MANDA NO MAPA-MUNDI. Antes o P2 sempre copiava nuvem/passaros do P1; quando o
-- P1 entrava no mapa onde o P2 ja estava, a tela do P2 "pulava" para sincronizar. Agora
-- quem ENTROU PRIMEIRO no mapa-mundi e a referencia (nao se mexe) e quem chegou depois
-- se ajusta (ao chegar, escondido pela transicao). Empate/sem relogio = P1 manda.
local wEnter = nil           -- segundo (os.time) em que EU entrei no mapa-mundi
local function nowSec()
  if os and os.time then
    local ok, t = pcall(os.time)
    if ok and type(t) == "number" then return math.floor(t) end
  end
  return 0
end
local function worldHost(peerEnter)
  local me = wEnter or 0
  if me == 0 or not peerEnter or peerEnter == 0 then return "p1" end
  if peerEnter < me then return K.PEER end
  if peerEnter > me then return K.ROLE end
  return "p1"
end

-- Roda DENTRO de C2Scene_SprAdd: o jogo esta prestes a copiar SprX/SprY da
-- tarefa e o ponteiro do quadro ($55) para o sprite que vai ser desenhado.
local function onSprAdd()
  local cur = u16(W.CUR)
  if cur == wLeadRec then
    -- meu lider: anota o quadro que esta sendo desenhado (vai para o outro jogador)
    wLeadFp = u16(W.FRAMEPTR)
    wLeadFb = u8(W.FRAMEPTR + 2)
    return
  end
  if wApply and cur == wApply.rec then
    if not wSaved then
      wSaved = { rec = cur, x = u16(cur + W.SPRX), y = u16(cur + W.SPRY) }
    end
    w16(cur + W.SPRX, wApply.x)
    w16(cur + W.SPRY, wApply.y)
    if wApply.fp ~= 0 then            -- quadro exato do outro jogador
      w16(W.FRAMEPTR, wApply.fp)
      w8(W.FRAMEPTR + 2, wApply.fb)
    end
  elseif wHide and cur == wHide then
    if not wSaved then
      wSaved = { rec = cur, x = u16(cur + W.SPRX), y = u16(cur + W.SPRY) }
    end
    w16(cur + W.SPRX, u16(W.BG2H) + 0x140)   -- fora da tela
    w16(cur + W.SPRY, u16(W.BG2V) + 0x140)
  end
end

local function onCalcStart()
  local cur = u8(A.OBJ_CUR)
  if applyPeer and cur == u8(A.SLOT_MEMBER2) then
    writeObj(cur, applyPeer)
    return
  end
  if npcApply then
    local d = npcApply[cur]
    if d and npcMatches(cur, d, npcSkip) then writeObj(cur, d) end
  end
end

local function onCalcEnd()
  if hideM2 then
    local cur = u8(A.OBJ_CUR)
    if cur == u8(A.SLOT_MEMBER2) then
      w16(A.SCR_X + cur, 0x180) -- bem fora da tela (esquerda/acima)
      w16(A.SCR_Y + cur, 0x180)
    end
  end
end

-- --------------------------------------------------------------- loop
local frame, seq = 0, 0

-- ================================================================ CHAT DE JOGATINA
-- End alterna o painel. Digite pelo teclado e use Enter para enviar.
-- O painel nao captura os controles durante a jogatina; aberto, neutraliza somente
-- os botoes locais. Na batalha travada, o parceiro continua enviando seus comandos.
Chat.CHARS = {}
do
  for c = string.byte("A"), string.byte("Z") do
    local k = string.char(c)
    Chat.CHARS[#Chat.CHARS + 1] = { k, k }
  end
  for c = string.byte("0"), string.byte("9") do
    local k = string.char(c)
    Chat.CHARS[#Chat.CHARS + 1] = { k, k }
  end
  Chat.CHARS[#Chat.CHARS + 1] = { "Space", " " }
  Chat.CHARS[#Chat.CHARS + 1] = { "Period", "." }
  Chat.CHARS[#Chat.CHARS + 1] = { "Comma", "," }
  Chat.CHARS[#Chat.CHARS + 1] = { "Minus", "-" }
  Chat.CHARS[#Chat.CHARS + 1] = { "Apostrophe", "'" }
  Chat.CHARS[#Chat.CHARS + 1] = { "Slash", "/" }
  Chat.CHARS[#Chat.CHARS + 1] = { "Semicolon", ";" }
end

function Chat.keyDown(name)
  local ok, down = pcall(emu.isKeyPressed, name)
  return ok and down == true
end

function Chat.justPressed(name)
  local down = Chat.keyDown(name)
  local was = Chat.keys[name] == true
  Chat.keys[name] = down
  return down and not was
end

function Chat.path(role)
  return K.DIR .. "/chat_" .. role .. ".txt"
end

function Chat.readRole(role)
  local out = {}
  local f = io.open(Chat.path(role), "r")
  if not f then return out end
  for line in f:lines() do
    local stamp, id, message = line:match("^(%d+)|(%d+)|([^|]*)|END$")
    if stamp and id and message then
      out[#out + 1] = { role = role, stamp = tonumber(stamp), id = tonumber(id), text = message }
    end
  end
  f:close()
  return out
end

function Chat.writeOwn()
  local path = Chat.path(K.ROLE)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then f = io.open(path, "w") end
  if not f then return false end
  for _, m in ipairs(Chat.ownLog) do
    f:write(string.format("%d|%d|%s|END\n", m.stamp, m.id, m.text))
  end
  f:close()
  if os and os.rename then
    local ok, renamed = pcall(os.rename, tmp, path)
    if (not ok) or (not renamed) then
      -- O arquivo temporario continua valido; a proxima leitura pode usa-lo.
      local rf = io.open(tmp, "r")
      if rf then
        local data = rf:read("*a"); rf:close()
        local wf = io.open(path, "w")
        if wf then wf:write(data); wf:close() end
        os.remove(tmp)
      end
    end
  end
  return true
end

function Chat.refresh(force)
  if (not force) and frame < Chat.nextRead then return end
  Chat.nextRead = frame + 12 -- leitura 5 vezes por segundo, sem I/O excessivo
  local all = {}
  local myLog = Chat.readRole(K.ROLE)
  local peerLog = Chat.readRole(K.PEER)
  local myMax, peerMax, peerLatest = Chat.sequence, Chat.peerSeen, nil
  for _, m in ipairs(myLog) do
    all[#all + 1] = m
    if m.id > myMax then myMax = m.id end
  end
  for _, m in ipairs(peerLog) do
    all[#all + 1] = m
    if m.id > peerMax then peerMax = m.id; peerLatest = m end
  end
  Chat.sequence = myMax
  table.sort(all, function(a, b)
    if a.stamp == b.stamp then
      if a.role == b.role then return a.id < b.id end
      return a.role == "p1"
    end
    return a.stamp < b.stamp
  end)
  while #all > 6 do table.remove(all, 1) end
  Chat.items = all
  if not Chat.initialized then
    Chat.peerSeen = peerMax
    Chat.initialized = true
  elseif peerMax > Chat.peerSeen then
    Chat.peerSeen = peerMax
    if peerLatest then
      Chat.toast = peerLatest.text
      Chat.toastUntil = frame + 210
    end
  end
end

function Chat.send()
  local message = (Chat.input or ""):gsub("|", ""):gsub("[\r\n]", ""):upper()
  message = message:gsub("^%s+", ""):gsub("%s+$", "")
  if message == "" then Chat.input = ""; return end
  if #message > 32 then message = message:sub(1, 32) end
  Chat.sequence = Chat.sequence + 1
  local stamp = (os and os.time and os.time()) or frame
  Chat.ownLog[#Chat.ownLog + 1] = { role = K.ROLE, stamp = stamp, id = Chat.sequence, text = message }
  while #Chat.ownLog > 8 do table.remove(Chat.ownLog, 1) end
  Chat.writeOwn()
  Chat.input = ""
  Chat.refresh(true)
end

Chat.pollInput = function()
  local endKey = Chat.keyDown("End")
  local endWas = Chat.keys.End == true
  Chat.keys.End = endKey
  if endKey and not endWas then
    Chat.open = not Chat.open
    if Chat.open then
      Chat.keys = { End = true }
      Chat.input = ""
      Chat.refresh(true)
    else
      Chat.input = ""
    end
  end
  if not Chat.open then return end
  if Chat.justPressed("Enter") then
    Chat.send()
    return
  end
  if Chat.justPressed("Delete") then
    Chat.input = Chat.input:sub(1, -2)
    return
  end
  for _, pair in ipairs(Chat.CHARS) do
    if Chat.justPressed(pair[1]) then
      if #Chat.input < 32 then Chat.input = Chat.input .. pair[2] end
      break
    end
  end
end

function Chat.clip(value, maxChars)
  value = tostring(value or "")
  if #value <= maxChars then return value end
  return value:sub(1, maxChars - 2) .. ".."
end

Chat.draw = function()
  Chat.refresh(false)
  if Chat.open then
    local x, y, w, h = 8, 141, 240, 78
    G.rect(x - 1, y - 1, w + 2, h + 2, 0xD8E2F4, false)
    G.rect(x, y, w, h, 0x081326, true)
    G.rect(x + 1, y + 1, w - 2, h - 2, 0x172943, true)
    G.str(x + 10, y + 6, "CHAT", 0xFFFFFF)
    G.rect(x + 8, y + 18, w - 16, 1, 0x52698F, true)
    local first = math.max(1, #Chat.items - 2)
    local row = 0
    for i = first, #Chat.items do
      local m = Chat.items[i]
      -- A cor diferencia visualmente as mensagens locais e recebidas, sem rotulos.
      local color = (m.role == K.ROLE) and 0xAFC8F4 or 0x83D9B6
      G.str(x + 10, y + 22 + row * 9, Chat.clip(m.text, 39), color)
      row = row + 1
    end
    if row == 0 then G.str(x + 10, y + 29, "SEM MENSAGENS", 0x778CA9) end
    G.rect(x + 8, y + 51, w - 16, 14, 0x09172B, true)
    G.rect(x + 8, y + 51, w - 16, 14, 0x52698F, false)
    local cursor = (frame // 30) % 2 == 0 and "_" or " "
    G.str(x + 12, y + 54, "> " .. Chat.clip(Chat.input, 32) .. cursor, 0xFFFFFF)
    G.str(x + 10, y + 68, "ENTER  ENVIAR", 0x8298B8)
    G.str(x + w - 76, y + 68, "END  FECHAR", 0x8298B8)
  elseif Chat.toast and frame < Chat.toastUntil then
    G.rect(8, 197, 240, 18, 0x081326, true)
    G.rect(8, 197, 240, 18, 0x718CB8, false)
    G.str(14, 201, Chat.clip(Chat.toast, 39), 0xE8EEF8)
  -- Fechado e sem mensagem nova: nao desenha indicador nem atalho.
  end
end
local peerSeq, peerChangedAt, peer = -1, 0, nil
local hostRole, lastLoc, lastPeerLoc = nil, nil, nil -- dono do cenario atual ("p1"/"p2"/nil)


-- ================================================================ NUVEM (mapa-mundi)
-- A nuvem e o BG3. Ele anda junto com o lider (mesmo passo do BG1, o terreno) e
-- ainda DERIVA sozinho (1 px para a esquerda a cada 4 quadros, 1 px para baixo a
-- cada 8) enquanto o objeto A nao esta no modo 8. Cada janela tem o proprio
-- contador, entao a nuvem ficava em lugares diferentes do cenario.
-- O que importa e a diferenca D = BG3 - BG1 (a deriva acumulada, ja somando o
-- passo pendente do lider). O P1 publica D e as fases (Var22) das tarefas da
-- nuvem; o P2 so escorrega o BG3 para BG1 + D do P1 (no maximo 1 px por quadro,
-- ou de uma vez se a diferenca for grande) e ajusta as fases se divergirem.
K.DRIFT_HANDLERS = { [0x75C3] = true, [0x75FD] = true } -- C2Scene_TaskBg3Drift / DriftWave
K.WAVE_HANDLER   = 0x7652                                -- C2Scene_TaskBg3Wave

local function findCloudTasks()
  local drift, wave
  for i = 0, W.TCOUNT - 1 do
    local rec = W.TASKS + i * W.TSIZE
    local h = u16(rec)
    if K.DRIFT_HANDLERS[h] then
      drift = drift or rec
    elseif h == K.WAVE_HANDLER then
      wave = wave or rec
    end
  end
  return drift, wave
end

-- deslocamento da nuvem em relacao ao terreno (16 bits), contando o passo pendente
local function cloudOffset()
  local pendX, pendY = u16(W.PENDX), u16(W.PENDY)
  return (u16(W.BG3H) + pendX - u16(W.BG1H)) % 0x10000,
         (u16(W.BG3V) + pendY - u16(W.BG1V)) % 0x10000
end

local function wrapDiff(a, b)   -- a - b como inteiro com sinal de 16 bits
  local d = (a - b) % 0x10000
  if d >= 0x8000 then d = d - 0x10000 end
  return d
end

local function stepToward(cur, tgt)
  local d = wrapDiff(tgt, cur)
  if d > 12 or d < -12 then return tgt end            -- longe: salta de uma vez
  if d > 1 then d = 1 elseif d < -1 then d = -1 end   -- perto: 1 px por quadro
  return (cur + d) % 0x10000
end

local function syncClouds(p)
  if p.dh == nil or p.dv == nil then return "" end
  local pendX, pendY = u16(W.PENDX), u16(W.PENDY)
  local curH, curV = cloudOffset()
  local nh, nv = stepToward(curH, p.dh), stepToward(curV, p.dv)
  -- o passo pendente ainda vai ser somado pela tarefa: desconta para o BG3 final
  -- ficar exatamente em BG1 + D
  w16(W.BG3H, (u16(W.BG1H) + nh - pendX) % 0x10000)
  w16(W.BG3V, (u16(W.BG1V) + nv - pendY) % 0x10000)
  local drift, wave = findCloudTasks()
  if drift and p.drift and p.drift >= 0 then
    if math.abs(wrapDiff(p.drift, u16(drift + W.VAR22))) > 4 then w16(drift + W.VAR22, p.drift) end
  end
  if wave and p.wave and p.wave >= 0 then
    if math.abs(wrapDiff(p.wave, u16(wave + W.VAR22))) > 4 then w16(wave + W.VAR22, p.wave) end
  end
  return " nuvem:ok"
end

-- ================================================================ PASSAROS (mapa-mundi)
-- Os passaros (e outros bichos animados do cenario) sao tarefas de SCRIPT
-- (handler C2Scene_TaskRunScript = $0F63): o script define posicao, velocidade e
-- animacao e fica em MoveFrames. Cada janela comecava o cenario em um instante
-- diferente, entao os passaros ficavam em fases/lugares diferentes.
-- O P1 e a referencia: publica o registro inteiro (64 bytes) de cada tarefa de
-- script ANIMADA E EM MOVIMENTO (state_w_p1_birds.txt). O P2 pareia as dele com as
-- do P1 pela ordem dos slots e, se a posicao divergir alem de uma folga pequena,
-- copia o registro inteiro (posicao + velocidade + estado do script + animacao).
-- Depois disso as duas janelas rodam o mesmo script na mesma fase.
K.BIRD_HANDLER = 0x0F63         -- C2Scene_TaskRunScript
K.BIRD_ANIM    = 0x0B           -- .AnimPtr (16 bits): != 0 = tem animacao (e sprite)
local BIRD_SPRX, BIRD_SPRY = 0x14, 0x18
local BIRD_XVEL, BIRD_YVEL = 0x1C, 0x20
local MAP_W_PX, MAP_H_PX   = 1536, 1024   -- C2Scene_WrapTaskPos
K.BIRD_MIN_SLACK = 6            -- px de folga antes de copiar (atraso do arquivo)

local function s16(v) if v >= 0x8000 then return v - 0x10000 end return v end

local function isBirdTask(rec)
  if u16(rec) ~= K.BIRD_HANDLER then return false end
  if u16(rec + K.BIRD_ANIM) == 0 then return false end
  return u16(rec + 0x1A) ~= 0 or u16(rec + 0x1C) ~= 0
      or u16(rec + 0x1E) ~= 0 or u16(rec + 0x20) ~= 0
end

local function findBirdTasks()
  local list = {}
  for i = 0, W.TCOUNT - 1 do
    local rec = W.TASKS + i * W.TSIZE
    if isBirdTask(rec) then list[#list + 1] = rec end
  end
  return list
end

-- para o log: slot:handler de toda tarefa com animacao (ajuda a conferir o handler)
local function dumpSpriteTasks()
  local t = {}
  for i = 0, W.TCOUNT - 1 do
    local rec = W.TASKS + i * W.TSIZE
    local h = u16(rec)
    if h ~= 0 and u16(rec + K.BIRD_ANIM) ~= 0 and #t < 16 then
      t[#t + 1] = string.format("%d:%04X", i, h)
    end
  end
  return table.concat(t, " ")
end

local function recToHex(rec)
  local t = {}
  for i = 0, W.TSIZE - 1 do t[#t + 1] = string.format("%02X", u8(rec + i)) end
  return table.concat(t)
end

local function writeBirds(n, loc)
  local list = findBirdTasks()
  local parts = {}
  for k = 1, #list do parts[k] = recToHex(list[k]) end
  local f = io.open(K.DIR .. "/state_w_" .. K.ROLE .. "_birds.txt", "w")
  if not f then return end
  f:write(string.format("%d|%d|%s|END", n, loc, table.concat(parts, ";")))
  f:close()
end

local function readBirds(role)
  local f = io.open(K.DIR .. "/state_w_" .. role .. "_birds.txt", "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  if not line then return nil end
  local n, loc, body = line:match("^(%-?%d+)|(%-?%d+)|([^|]*)|END$")
  if not n then return nil end
  local t = { seq = tonumber(n), loc = tonumber(loc), recs = {} }
  for rec in body:gmatch("[^;]+") do
    if #rec == W.TSIZE * 2 then t.recs[#t.recs + 1] = rec end
  end
  return t
end

local function hexByte(hx, off) return tonumber(hx:sub(off * 2 + 1, off * 2 + 2), 16) or 0 end
local function hexWord(hx, off) return hexByte(hx, off) + hexByte(hx, off + 1) * 256 end

local function wrapDelta(a, b, size)      -- a - b no mapa que da a volta, em [-size/2, size/2)
  local d = (a - b) % size
  if d >= size / 2 then d = d - size end
  return d
end

local function syncBirds(wp)
  local b = readBirds(K.PEER)
  if not b or not wp then return "" end
  if b.loc ~= wp.loc or math.abs(b.seq - wp.seq) > 8 then return "" end  -- arquivo velho
  local mine = findBirdTasks()
  local n = math.min(#mine, #b.recs)
  for k = 1, n do
    local rec, hx = mine[k], b.recs[k]
    local dx = wrapDelta(s16(hexWord(hx, BIRD_SPRX)), s16(u16(rec + BIRD_SPRX)), MAP_W_PX)
    local dy = wrapDelta(s16(hexWord(hx, BIRD_SPRY)), s16(u16(rec + BIRD_SPRY)), MAP_H_PX)
    local speed = math.abs(s16(hexWord(hx, BIRD_XVEL))) + math.abs(s16(hexWord(hx, BIRD_YVEL)))
    local slack = K.BIRD_MIN_SLACK + 3 * speed
    if math.abs(dx) > slack or math.abs(dy) > slack then
      for i = 0, W.TSIZE - 1 do w8(rec + i, hexByte(hx, i)) end
    end
  end
  return string.format(" passaros:%d/%d", n, #b.recs)
end

-- ================================================================ BATALHA HIBRIDA
-- Toda batalha que comeca no campo passa por EngCall_BattleMain ($C1:0000).
-- Nesse ponto quem esta batalhando decide:
--   * o outro jogador esta PERTO (mesmo mapa, livre, a ate NEAR_TILES tiles)?
--       -> BATALHA EM DUPLA: grava um savestate AGORA (instante do inicio da
--          batalha) + um pedido (joint_req_<jogador>.txt) e espera o ACK. A outra janela
--          carrega esse savestate e responde. A partir dai as duas janelas
--          rodam em lockstep: no inputPolled de cada frame as duas trocam os
--          botoes fisicos (com atraso de LOCK_DELAY frames, como netplay) e
--          aplicam EXATAMENTE os mesmos botoes. O menu de comandos de cada
--          personagem (BattleMenu_ActivePc) obedece so o controle do dono:
--          slot 1 e 3 = quem iniciou, slot 2 = o parceiro. Fora de menu os
--          botoes dos dois sao somados (avancar textos, tela de resultado).
--          Termina quando a batalha acaba e o campo volta (as duas janelas
--          detectam no mesmo frame, pela memoria emulada).
--       -> senao: batalha SOLO (a janela batalha sozinha, a outra continua
--          explorando; o P1 publica "ocupado" para a outra janela esconder
--          o membro 2).
-- Lockstep so funciona se as duas janelas forem IDENTICAS em todo frame, por isso
-- durante o lockstep nenhum gancho/escrita deste script mexe na memoria do jogo.
-- Um checksum da WRAM e trocado a cada DIGEST_EVERY frames: se divergir, o
-- lockstep e abortado (cada janela segue com a propria copia da batalha).
K.NEAR_DIST       = K.NEAR_TILES * 0x100  -- posicao: 256 unidades por tile (16 px)
K.LOCK_DELAY      = 3        -- frames de atraso nos botoes (3 = 50 ms)
K.LOCK_WAIT_S     = 4.0      -- tempo maximo esperando o outro frame (s)
K.LOCK_WAIT_ITER  = 400000   -- ... e em tentativas (caso o relogio nao exista)
K.JOINT_ACK_S     = 3.0      -- tempo esperando o outro aceitar o pedido
K.JOINT_ACK_ITER  = 300000
K.DIGEST_EVERY    = 60
K.RELEASE_OK      = 45       -- frames seguidos com o campo livre para soltar o lockstep
K.RELEASE_MAXWAIT = 3600     -- ... ou no maximo 60 s depois do fim da batalha

local battleRunning = false      -- entre $C1:0000 e $C1:0006
local lock = nil                 -- sessao de lockstep (nil = janelas independentes)
local restoreLeader = nil        -- true depois de carregar o estado do outro: devolve a party
local lastJointId = nil
local jointSeq = 0
local jointNote, jointNoteUntil = nil, 0
local lockNote, lockNoteUntil = nil, 0

-- Batalha SOLO: o membro 2 da party e o personagem do OUTRO jogador, que esta
-- longe explorando. Se ele entrasse na luta apareceria uma duplicata. Entao, so
-- durante a batalha solo, os slots 2 e 3 da party viram "vazio" ($80, o mesmo valor
-- de uma party de 1 personagem: o motor de batalha ja trata isso) e voltam ao valor
-- original assim que a batalha termina de vez ($C0:18AB), ANTES do campo ser refeito
-- (Party_ReinitIfChanged compara a party com a copia do load e nao pode ver o $80).
local soloSaved = nil     -- { slot2, slot3 } originais enquanto a batalha solo roda

-- Ligado por padrao. Para desligar (so por sua conta): COOP_SOLO_HIDE = false no cabecalho.
-- $80 e o valor de "slot vazio" que o proprio jogo grava na party ($7E:2980..2982).
K.SOLO_HIDE = (COOP_SOLO_HIDE ~= false)

local function soloHidePartner()
  if not K.SOLO_HIDE then return end
  if soloSaved then return end
  soloSaved = { u8(A.PARTY + 1), u8(A.PARTY + 2) }
  if soloSaved[1] < 0x80 then w8(A.PARTY + 1, 0x80) end
  if soloSaved[2] < 0x80 then w8(A.PARTY + 2, 0x80) end
end

local function soloRestorePartner()
  if not soloSaved then return end
  w8(A.PARTY + 1, soloSaved[1])
  w8(A.PARTY + 2, soloSaved[2])
  soloSaved = nil
end

-- O Mesen 2 so deixa criar/carregar savestate dentro de um callback de execucao.
-- Registra um callback, roda fn() uma unica vez e remove.
local function runInExec(fn)
  local ref, done = nil, false
  local function cb()
    if done then return end
    done = true
    pcall(emu.removeMemoryCallback, ref, emu.callbackType.exec,
          0x000000, 0xFFFFFF, emu.cpuType.snes)
    fn()
  end
  local ok, r = pcall(emu.addMemoryCallback, cb, emu.callbackType.exec,
                      0x000000, 0xFFFFFF, emu.cpuType.snes)
  if ok then ref = r else done = true; pcall(fn) end
end

local function clock()
  if os and os.clock then return os.clock() end
  return 0
end

-- O Mesen 2 aborta o script se um callback passar de ~1 s ("Maximum execution time"):
-- nenhuma espera pode durar mais que K.MAX_WAIT_S (se estourar, o recurso so se desfaz).
K.MAX_WAIT_S = tonumber(COOP_MAX_WAIT) or 0.45
local function newWait(seconds, maxIter)
  if seconds > K.MAX_WAIT_S then seconds = K.MAX_WAIT_S end
  return { t0 = clock(), s = seconds, n = 0, max = maxIter }
end
local function waitExpired(w)
  w.n = w.n + 1
  return (clock() - w.t0) > w.s or w.n > w.max
end

-- ---- botoes <-> inteiro (12 bits). Sem operadores de bit (funciona em qualquer Lua)
K.PAD_KEYS = { "up", "down", "left", "right", "a", "b", "x", "y", "l", "r", "select", "start" }
K.PAD_BIT = {}
do
  local pw = 1
  for i = 1, #K.PAD_KEYS do K.PAD_BIT[i] = pw; pw = pw * 2 end
end
local function hasBit(v, i) return (v // K.PAD_BIT[i]) % 2 == 1 end

local function padToBits(t)
  local v = 0
  if type(t) ~= "table" then return 0 end
  for i, k in ipairs(K.PAD_KEYS) do
    if t[k] then v = v + K.PAD_BIT[i] end
  end
  return v
end

local function bitsToPad(v)
  local t = {}
  for i, k in ipairs(K.PAD_KEYS) do t[k] = hasBit(v, i) end
  return t
end

local function bitsOr(a, b)
  local r = 0
  for i = 1, #K.PAD_KEYS do
    if hasBit(a, i) or hasBit(b, i) then r = r + K.PAD_BIT[i] end
  end
  return r
end

local function sanitize(v)      -- direcoes opostas juntas se anulam
  if hasBit(v, 3) and hasBit(v, 4) then v = v - K.PAD_BIT[3] - K.PAD_BIT[4] end
  if hasBit(v, 1) and hasBit(v, 2) then v = v - K.PAD_BIT[1] - K.PAD_BIT[2] end
  return v
end

local function readPadBits()
  if Chat.open then return 0 end -- o parceiro continua a batalha; este jogador pausa os proprios comandos
  local ok, t = pcall(emu.getInput, 0, 0)
  if ok and type(t) == "table" then return padToBits(t) end
  return 0
end

-- ================================================================ ASSISTIR (v14)
-- Do boot ate o jogo detectar o 2o personagem (coopStarted), o P2 so ASSISTE o P1:
--   * no poll SPEC_S0 o P1 grava um savestate (spec_state_p1.bin) e fica parado ate
--     o P2 carregar (spec_ack_p2.txt): os dois partem do MESMO ponto (inclusive o save);
--   * depois o P1 publica os botoes de cada poll (spec_in_p1.txt, janela das ultimas
--     SPEC_WIN) e o P2 reproduz esses botoes (emulador deterministico), com ~SPEC_BUF
--     frames de folga. Se o botao ainda nao chegou, o P2 espera.
--   * o P2 tambem chega a "campo com 2 personagens" no mesmo frame que o P1; ai cada
--     um passa a jogar por conta propria e o coop normal comeca.
-- COOP_SPECTATE = false desliga (cada um joga o proprio jogo desde o titulo).
-- (O Lua aceita no maximo 200 variaveis locais por bloco: o modulo fica dentro de um
-- do...end e so Spec/specPoll aparecem no escopo principal.)
local Spec = { k = 0, phase = (COOP_SPECTATE ~= false) and "boot" or "off", note = "",
               base = 0, k0 = 0, cache = {}, last = 0, bits = {}, gate = 0,
               buffered = false, miss = 0, missed = {}, desync = false,
               loading = false, since = 0, lastAdvance = 0 }
do
local SPEC_S0  = 120      -- poll em que o estado inicial e gravado (~2 s de boot)
local SPEC_BUF = 30       -- folga do P2 (frames)
local SPEC_WIN = 150      -- botoes recentes mantidos no arquivo
local SPEC_GIVEUP_S = 180 -- tempo real maximo esperando o outro lado no inicio (s)
local SPEC_SILENT_S = 20  -- segundos sem NENHUM dado novo do P1 antes de desistir
local SPEC_ITER = 1000000 -- limite de tentativas por espera (caso o relogio nao exista)
local SPEC_ZERO = bitsToPad(0)

-- IMPORTANTE: o Mesen 2 mata o script se UM callback passar de ~1 s ("Maximum execution
-- time"). Por isso nenhuma espera aqui passa de K.MAX_WAIT_S: se o outro lado ainda nao
-- respondeu, o poll devolve o controle ao jogo e a espera continua no poll seguinte.
local function specBudget() return newWait(K.MAX_WAIT_S, SPEC_ITER) end

local function specNow() return (os and os.time) and os.time() or 0 end

-- Nas esperas, le arquivo no maximo a cada ~3 ms: abrir o mesmo arquivo milhares de vezes
-- por segundo atrapalha a ponte online (no Windows ela nao consegue trocar o arquivo aberto).
local function specDue(w)
  local c = clock()
  if c - (w.lastc or -1) >= 0.003 then w.lastc = c; return true end
  return false
end

local function specWrite(name, str)
  local f = io.open(K.DIR .. "/" .. name, "w")
  if not f then return false end
  f:write(str); f:close()
  return true
end

local function specRead(name, mode)
  local f = io.open(K.DIR .. "/" .. name, mode or "r")
  if not f then return nil end
  local d = f:read("*a"); f:close()
  return d
end

-- P1: publica os botoes recentes. "base" = tudo ate esse frame e implicitamente zero
-- (o P1 fica sem botoes enquanto espera o P2 carregar o estado).
local function specPublish(k)
  local parts = {}
  for i = math.max(Spec.base + 1, k - SPEC_WIN + 1), k do
    parts[#parts + 1] = string.format("%d:%d", i, Spec.bits[i] or 0)
  end
  specWrite("spec_in_p1.txt", string.format("%d|%d|%s|END", Spec.base, k, table.concat(parts, ";")))
  Spec.bits[k - SPEC_WIN - 5] = nil
end

-- P2: le os botoes publicados (so reanalisa se chegou algo novo)
local function specPull()
  local d = specRead("spec_in_p1.txt")
  if not d then return end
  local b, kk = d:match("^(%-?%d+)|(%-?%d+)|")
  if not kk or tonumber(kk) <= Spec.last then return end
  local ring = d:match("^%-?%d+|%-?%d+|([^|]*)|END")
  if not ring then return end
  Spec.last = tonumber(kk)
  Spec.lastAdvance = specNow()
  if tonumber(b) > Spec.gate then Spec.gate = tonumber(b) end
  for idx, bits in ring:gmatch("(%d+):(%d+)") do
    idx, bits = tonumber(idx), tonumber(bits)
    Spec.cache[idx] = bits
    if bits ~= 0 and Spec.missed[idx] then Spec.desync = true end  -- eu tinha assumido "nada apertado"
  end
end

-- true se o botao do frame k ja e conhecido (ou e implicitamente zero)
local function specWaitFor(k)
  local w = specBudget()
  while true do
    if Spec.cache[k] ~= nil or k <= Spec.gate then return true end
    if specDue(w) then specPull() end
    if Spec.cache[k] ~= nil or k <= Spec.gate then return true end
    if waitExpired(w) then return false end
  end
end

-- folga inicial do P2: so comeca a consumir quando o P1 ja esta SPEC_BUF frames a frente
local function specPrebuffer(k)
  local w = specBudget()
  while Spec.last < k + SPEC_BUF do
    if specDue(w) then specPull() end
    if waitExpired(w) then break end
  end
  Spec.buffered = true
end

-- P1: grava o estado inicial (so isso; a espera pelo P2 acontece nos polls seguintes)
local function specSyncP1(k)
  runInExec(function()
    local ok, data = pcall(emu.createSavestate)
    if not ok or type(data) ~= "string" or #data == 0 then
      Spec.phase, Spec.note = "off", "modo assistir: nao consegui gravar o estado"
      return
    end
    local f = io.open(K.DIR .. "/spec_state_p1.bin", "wb")
    if not f then
      Spec.phase, Spec.note = "off", "modo assistir: nao gravou spec_state_p1.bin"
      return
    end
    f:write(data); f:close()
    specWrite("spec_hello_p1.txt", string.format("%d|%d|END", k, #data))
    emu.log("coop: estado inicial gravado (" .. #data .. " bytes) no poll " .. k)
    Spec.k0, Spec.base, Spec.since = k, k, specNow()
    Spec.phase, Spec.note = "gate", "esperando o P2 carregar o estado..."
  end)
end

-- P2: procura o estado do P1 (espera limitada); devolve base, dados
local function specFindState()
  local w = specBudget()
  while true do
    if specDue(w) then
      local h = specRead("spec_hello_p1.txt")
      Spec.diag = "nada do P1 chegou ainda"
      if h then
        local b, l = h:match("^(%-?%d+)|(%-?%d+)|END")
        if b then
          local d = specRead("spec_state_p1.bin", "rb")
          Spec.diag = "estado " .. (d and #d or 0) .. "/" .. l .. " bytes"
          if d and #d == tonumber(l) then return tonumber(b), d end
        else
          Spec.diag = "hello do P1 invalido"
        end
      end
    end
    if waitExpired(w) then return nil end
  end
end

local function specLoadP2(base, data)
  runInExec(function()
    local ok, err = pcall(emu.loadSavestate, data)
    if not ok then
      Spec.phase, Spec.note = "off", "falha ao carregar o estado: " .. tostring(err)
      return
    end
    Spec.k, Spec.base, Spec.gate = base, base, base
    Spec.lastAdvance = specNow()
    specWrite("spec_ack_p2.txt", string.format("%d|END", base))
    emu.log("coop: estado do P1 carregado (poll " .. base .. ")")
    Spec.phase, Spec.note = "run", "assistindo o P1 (a tela e dele)"
  end)
end

specPoll = function()
  if coopStarted or Spec.phase == "off" then return false end
  Spec.k = Spec.k + 1
  local k = Spec.k

  if Spec.phase == "boot" or Spec.phase == "sync" then
    pcall(emu.setInput, SPEC_ZERO, 0, 0)        -- ninguem aperta nada no boot
    if Spec.phase == "boot" and k >= SPEC_S0 then
      Spec.phase, Spec.since = "sync", specNow()
      if K.ROLE == "p1" then specSyncP1(k) end
    elseif Spec.phase == "sync" and K.ROLE == "p2" and not Spec.loading then
      local base, data = specFindState()
      if base then
        Spec.loading = true
        specLoadP2(base, data)
      elseif specNow() - Spec.since > SPEC_GIVEUP_S then
        emu.log("coop: P2 desistiu do modo assistir: " .. tostring(Spec.diag))
        Spec.phase, Spec.note = "off", "nao recebi o estado do P1 (jogo livre)"
        return false
      end
    end
    return true
  end

  if Spec.phase == "gate" then                  -- so o P1: espera o P2 confirmar
    local w, acked = specBudget(), false
    while true do
      if specDue(w) then
        local a = specRead("spec_ack_p2.txt")
        if a and a:match("^(%-?%d+)|END") == tostring(Spec.k0) then acked = true; break end
      end
      if waitExpired(w) then break end
    end
    if acked then
      Spec.phase, Spec.note = "run", "o P2 esta assistindo a sua tela"
    else
      if specNow() - Spec.since > SPEC_GIVEUP_S then
        Spec.phase, Spec.note = "off", "P2 nao respondeu: sem modo assistir"
        return false
      end
      pcall(emu.setInput, SPEC_ZERO, 0, 0)      -- parado: o P2 ainda esta carregando
      Spec.base = k                             -- esses frames sao "zero" para o P2
      specPublish(k)
      return true
    end
  end

  if Spec.phase == "run" then
    if K.ROLE == "p1" then
      Spec.bits[k] = readPadBits()              -- o que o jogo recebe de verdade
      specPublish(k)
      return false                              -- o P1 joga normalmente
    end
    if Spec.desync then
      Spec.phase, Spec.note = "off", "dessincronizei do P1 (jogo livre)"
      return false
    end
    specPull()
    if k > Spec.gate and not Spec.buffered then specPrebuffer(k) end
    if specWaitFor(k) then
      Spec.miss = 0
    else
      Spec.miss = Spec.miss + 1
      Spec.missed[k] = true
      local silent = specNow() - Spec.lastAdvance
      if silent >= SPEC_SILENT_S or k < Spec.last - SPEC_WIN + 1 then
        emu.log("coop: P2 perdeu o P1: " .. silent .. "s sem dados, k=" .. k .. " ultimo=" .. Spec.last)
        Spec.phase, Spec.note = "off", "perdi o sinal do P1 (jogo livre)"
        return false
      end
    end
    local bits = Spec.cache[k] or 0
    Spec.cache[k - 2] = nil
    Spec.missed[k - 600] = nil
    pcall(emu.setInput, bitsToPad(bits), 0, 0)  -- os botoes do P1 no lugar dos do P2
    return true
  end
  return false
end

function Spec.banner()
  if Spec.phase == "boot" then return "preparando (nao aperte nada)" end
  if Spec.phase == "sync" then
    return "sincronizando o estado inicial... " .. (Spec.diag and ("(" .. Spec.diag .. ")") or "")
  end
  if Spec.phase == "gate" then
    local t = specNow() - Spec.since
    return Spec.note .. " " .. t .. "s (sem resposta do P2)"
  end
  if Spec.phase == "run" then
    if K.ROLE == "p2" and Spec.miss > 0 then
      return "assistindo o P1 (esperando dados dele ha " .. (specNow() - Spec.lastAdvance) .. "s)"
    end
    return Spec.note
  end
  if Spec.note ~= "" then return Spec.note end
  return "aguardando campo com 2 personagens"
end
end   -- fim do bloco ASSISTIR

-- ---- arquivos de troca
local function readReq()
  local f = io.open(K.DIR .. "/joint_req_" .. K.PEER .. ".txt", "r")
  if not f then return nil end
  local line = f:read("*l"); f:close()
  if not line then return nil end
  local id, role, loc, x, y, m2 =
    line:match("^([^|]+)|([^|]+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|END$")
  if not id then return nil end
  return { id = id, role = role, loc = tonumber(loc), x = tonumber(x),
           y = tonumber(y), m2 = tonumber(m2) }
end

local function writeReq(id, role, loc, x, y, m2)
  local f = io.open(K.DIR .. "/joint_req_" .. K.ROLE .. ".txt", "w")
  if not f then return false end
  f:write(string.format("%s|%s|%d|%d|%d|%d|END", id, role, loc, x, y, m2))
  f:close()
  return true
end

local function writeAck(id, v)
  local f = io.open(K.DIR .. "/joint_ack_" .. K.PEER .. ".txt", "w")
  if not f then return end
  f:write(string.format("%s|%d|END", id, v))
  f:close()
end

local function readAck(id)
  local f = io.open(K.DIR .. "/joint_ack_" .. K.ROLE .. ".txt", "r")
  if not f then return nil end
  local line = f:read("*l"); f:close()
  if not line then return nil end
  local aid, v = line:match("^([^|]+)|(%d)|END$")
  if aid == id then return tonumber(v) end
  return nil
end

-- ---- sessao de lockstep
local function newLock(id, host)
  local L = { id = id, host = host, guest = (host == "p1") and "p2" or "p1",
              k = 0, mine = {}, ring = {}, myChk = {}, peerChk = {}, chkOut = {},
              ended = false, endedAt = 0, okFrames = 0 }
  for i = 0, K.LOCK_DELAY - 1 do L.mine[i] = 0 end
  return L
end

local function lockEnd(why, warn)
  emu.log(string.format("coop: lockstep terminou (%s) k=%d", why, lock and lock.k or -1))
  lock = nil
  lockNote = (warn and "ATENCAO: " or "") .. why
  lockNoteUntil = frame + 600
  autoReset(); autoTries = 0
end

local function lockPath(role) return K.DIR .. "/lock_" .. role .. ".txt" end

local function writeLockOut(L, k)
  local f = io.open(lockPath(K.ROLE), "w")
  if not f then return end
  f:write(string.format("%s|%d|%s|%s|END", L.id, k,
    table.concat(L.ring, ";"), table.concat(L.chkOut, ";")))
  f:close()
end

local function readLockIn(L)
  local f = io.open(lockPath(K.PEER), "r")
  if not f then return nil end
  local line = f:read("*l"); f:close()
  if not line or line:sub(-4) ~= "|END" then return nil end
  local id, k, ring, chk = line:match("^([^|]*)|(%-?%d+)|([^|]*)|([^|]*)|END$")
  if not id or id ~= L.id then return nil end
  local e = { k = tonumber(k), pads = {}, chk = {} }
  for fr, bits in ring:gmatch("(%d+):(%d+)") do e.pads[tonumber(fr)] = tonumber(bits) end
  for kk, dd in chk:gmatch("(%d+):(%d+)") do e.chk[tonumber(kk)] = tonumber(dd) end
  return e
end

-- resumo da memoria emulada (so leitura): se as duas janelas divergirem, aparece aqui
local function digest()
  local h = 17
  for a = 0x0000, 0x1FFF do h = (h * 33 + u8(a)) % 4294967291 end
  for a = 0x95D0, 0x96FF do h = (h * 33 + u8(a)) % 4294967291 end
  return h
end

local function waitPeerPad(L, k)
  local w = newWait(K.LOCK_WAIT_S, K.LOCK_WAIT_ITER)
  while true do
    local e = readLockIn(L)
    if e then
      for kk, dd in pairs(e.chk) do L.peerChk[kk] = dd end
      local v = e.pads[k]
      if v ~= nil then return v end
    end
    if waitExpired(w) then return nil end
  end
end

-- Dono de cada personagem da batalha: slot 1 (2o da party de quem iniciou) = o convidado;
-- slots 0 e 2 = quem iniciou. (O convidado so entra se o lider dele for o membro 2 do anfitriao.)
function A.slotOwner(L, slot)
  return (slot == 1) and L.guest or L.host
end

function A.stripLR(v)
  if hasBit(v, 3) then v = v - K.PAD_BIT[3] end
  if hasBit(v, 4) then v = v - K.PAD_BIT[4] end
  return v
end

function A.onlyLR(v)
  local r = 0
  if hasBit(v, 3) then r = r + K.PAD_BIT[3] end
  if hasBit(v, 4) then r = r + K.PAD_BIT[4] end
  return r
end

-- O parceiro (name) tem algum personagem ja pronto esperando comando?
function A.readyFor(L, name)
  for s = 0, 2 do
    if A.slotOwner(L, s) == name and u8(A.BM_ROSTER + s) < 0x80 then return true end
  end
  return false
end

-- Qual personagem esta com o menu na tela? Devolve slot (0..2, -1 = nenhum) e se e o
-- menu principal (livre para trocar de personagem com Esq/Dir).
-- Usa o roster (o que o jogo realmente mostra), nao so o ActivePc, que atualiza depois.
function A.menuState()
  if not battleRunning then return -1, false end
  local a = u8(K.BM_ACTIVE_PC)
  if u8(A.BM_SUBMENU) ~= 0 or u8(A.BM_TARGETSEL) ~= 0 then
    if a < 3 then return a, false end    -- tecnica/item/alvo: continua com quem abriu
    return -1, false
  end
  local idx = u8(A.BM_ROSTER_IDX)
  if idx < 3 then
    local sl = u8(A.BM_ROSTER + idx)
    if sl < 3 then return sl, true end
  end
  if a < 3 then return a, true end
  return -1, false
end

-- Cada jogador controla SO o personagem dele:
--   * o menu na tela obedece apenas o dono daquele personagem;
--   * o dono nao pode girar (Esq/Dir) o menu para o personagem do parceiro;
--   * o parceiro, se o personagem dele ja esta pronto, puxa o menu para ele com Esq/Dir
--     (os outros botoes dele sao ignorados ate la);
--   * sem menu na tela (textos, resultado) os botoes dos dois sao somados.
local function routePads(L, b1, b2)
  local slot, mainMenu = A.menuState()
  if slot < 0 then return sanitize(bitsOr(b1, b2)) end
  local owner = A.slotOwner(L, slot)
  local mine  = (owner == "p1") and b1 or b2
  local other = (owner == "p1") and b2 or b1
  local otherName = (owner == "p1") and "p2" or "p1"
  if mainMenu then
    mine = A.stripLR(mine)
    local lr = A.onlyLR(other)
    if lr ~= 0 and A.readyFor(L, otherName) then mine = bitsOr(mine, lr) end
  end
  return sanitize(mine)
end

-- Roda no inputPolled de CADA frame enquanto houver lockstep.
lockPoll = function()
  local L = lock
  if not L then return false end
  local k = L.k

  -- 1) soltar o lockstep quando a batalha acabou e o campo voltou (decisao so
  --    com memoria emulada: as duas janelas decidem no mesmo k)
  if L.ended then
    local free = (u8(A.CONTROL) == 1) and ((u8(A.SCENE_FLAGS) % 2) == 0)
    if free then L.okFrames = L.okFrames + 1 else L.okFrames = 0 end
    if L.okFrames >= K.RELEASE_OK or (k - L.endedAt) >= K.RELEASE_MAXWAIT then
      lockEnd("batalha em dupla terminou", false)
      return false
    end
  end

  -- 2) publica o meu botao para o frame k + LOCK_DELAY
  local mineBits = readPadBits()
  L.mine[k + K.LOCK_DELAY] = mineBits
  L.ring[#L.ring + 1] = string.format("%d:%d", k + K.LOCK_DELAY, mineBits)
  if #L.ring > 16 then table.remove(L.ring, 1) end
  if k == 2 or (k > 0 and k % K.DIGEST_EVERY == 0) then
    L.myChk[k] = digest()
    L.chkOut[#L.chkOut + 1] = string.format("%d:%d", k, L.myChk[k])
    if #L.chkOut > 4 then table.remove(L.chkOut, 1) end
  end
  writeLockOut(L, k)

  -- 3) pega o botao do outro para o frame k (espera se ele ainda nao chegou la)
  local m = L.mine[k] or 0
  L.mine[k] = nil
  local p = 0
  if k >= K.LOCK_DELAY then
    p = waitPeerPad(L, k)
    if p == nil then
      lockEnd("o outro jogador parou de responder", true)
      return false
    end
  end

  -- 4) confere os checksums ja recebidos
  for kk, dd in pairs(L.peerChk) do
    local mine = L.myChk[kk]
    if mine ~= nil then
      if mine ~= dd then
        emu.log(string.format("coop: DESSINCRONIA em k=%d (meu %d, outro %d)", kk, mine, dd))
        lockEnd("dessincronizou (batalha segue separada)", true)
        return false
      end
      L.peerChk[kk] = nil
      L.myChk[kk] = nil
    end
  end

  -- 5) os dois lados aplicam os mesmos botoes
  local b1 = (K.ROLE == "p1") and m or p
  local b2 = (K.ROLE == "p2") and m or p
  pcall(emu.setInput, bitsToPad(routePads(L, b1, b2)), 0, 0)
  L.k = k + 1
  return true
end

local function lockDraw()
  local L = lock
  local mySlot = (K.ROLE == L.host) and 1 or 2
  text(2, string.format("coop %s | BATALHA EM DUPLA (voce = personagem %d)  frame %d", K.ROLE, mySlot, L.k))
  local sl = A.menuState()
  local who = "-"
  if sl >= 0 then
    who = ((A.slotOwner(L, sl) == K.ROLE) and "SUA vez" or "vez do parceiro") .. " (slot " .. sl .. ")"
  end
  text(14, "menu: " .. who)
  if L.ended then text(26, "fim da batalha...") end
end

-- ---- decisao: perto ou longe?
local function jointCandidate()
  if not K.JOINT_ON then return false, "desligada" end
  if not K.IO_OK then return false, "I/O indisponivel" end
  local loc = u16(A.LOC_ID)
  if loc >= 0x01F0 then return false, "fora do campo" end
  local off1 = u8(A.SLOT_LEADER)
  if off1 >= 0x80 or u8(A.SLOT_MEMBER2) >= 0x80 then return false, "sem membro 2" end
  local p = peer
  if not p then return false, "sem sinal do outro jogador" end
  if (frame - peerChangedAt) > 90 then return false, "sinal do outro jogador velho" end
  if p.busy == 1 then return false, "outro jogador ocupado" end
  if p.ctrl ~= 1 then return false, "outro jogador em cutscene/menu" end
  if p.loc ~= loc then return false, "outro jogador em outro mapa" end
  if p.leader ~= u8(A.PARTY + 1) then return false, "party diferente" end
  local dx = math.abs(p.x - u16(A.POS_X + off1))
  local dy = math.abs(p.y - u16(A.POS_Y + off1))
  if math.max(dx, dy) > K.NEAR_DIST then
    return false, string.format("outro jogador longe (%d tiles)", math.floor(math.max(dx, dy) / 0x100))
  end
  return true
end

local function publishBusy()
  if not K.IO_OK then return end
  local off1 = u8(A.SLOT_LEADER)
  seq = seq + 1
  local t = { seq = seq, loc = u16(A.LOC_ID), x = 0, y = 0, facing = 0, row = 0, col = 0,
              timer = 0, mode = 0, ctrl = 0, leader = u8(A.PARTY), m2 = u8(A.PARTY + 1),
              plo = 0, phi = 0, host = 0, busy = 1 }
  if off1 < 0x80 then
    t.x, t.y = u16(A.POS_X + off1), u16(A.POS_Y + off1)
  end
  writeMine(t)
end

-- Roda DENTRO do gancho de $C1:0000: o jogo esta prestes a entrar na batalha.
local function tryStartJoint()
  local ok, why = jointCandidate()
  if not ok then
    jointNote = "batalha SOLO: " .. tostring(why)
    return false
  end
  local sok, data = pcall(emu.createSavestate)
  if not sok or type(data) ~= "string" or #data == 0 then
    jointNote = "batalha SOLO: nao consegui gravar o estado"
    return false
  end
  local f = io.open(K.DIR .. "/joint_state_" .. K.ROLE .. ".bin", "wb")
  if not f then
    jointNote = "batalha SOLO: nao gravou joint_state_<jogador>.bin"
    return false
  end
  f:write(data); f:close()

  jointSeq = jointSeq + 1
  local id = string.format("%s%d_%d", K.ROLE, jointSeq, math.floor(clock() * 1000))
  local off1 = u8(A.SLOT_LEADER)
  if not writeReq(id, K.ROLE, u16(A.LOC_ID), u16(A.POS_X + off1), u16(A.POS_Y + off1),
                  u8(A.PARTY + 1)) then
    jointNote = "batalha SOLO: nao gravou joint_req_<jogador>.txt"
    return false
  end

  -- espera o outro carregar (o emulador fica parado aqui por uma fracao de segundo)
  local w = newWait(K.JOINT_ACK_S, K.JOINT_ACK_ITER)
  local ack = nil
  while true do
    ack = readAck(id)
    if ack ~= nil then break end
    if waitExpired(w) then break end
  end
  if ack == 1 then
    lock = newLock(id, K.ROLE)
    autoReset(); autoTries = 0
    jointNote = "batalha EM DUPLA"
    emu.log("coop: batalha em dupla iniciada, id " .. id)
    return true
  end
  writeReq(id, "cancel", 0, 0, 0, 0)     -- o outro nao pode mais carregar este pedido
  jointNote = (ack == 0) and "batalha SOLO: o outro jogador recusou" or "batalha SOLO: o outro nao respondeu"
  return false
end

local function onBattleEnter()
  battleRunning = true
  if lock then                         -- outra batalha dentro da sessao (ex.: chefe em fases)
    lock.ended = false; lock.okFrames = 0
    return
  end
  if not tryStartJoint() then
    publishBusy()          -- (antes de esconder o parceiro: publica a party real)
    soloHidePartner()
  end
  jointNoteUntil = frame + 400
end

local function onBattleExit()
  battleRunning = false
  if lock then
    lock.ended = true
    lock.endedAt = lock.k
    lock.okFrames = 0
  end
end

local function onBattleBack()
  soloRestorePartner()
end

-- Lado "convidado": ve o pedido do outro, confere se esta perto e carrega o estado.
local function jointPoll()
  if lock or battleRunning or not K.JOINT_ON then return end
  local req = readReq()
  if (not req) or req.id == lastJointId or req.role ~= K.PEER then return end
  lastJointId = req.id

  local loc = u16(A.LOC_ID)
  local off1 = u8(A.SLOT_LEADER)
  local why = nil
  if loc ~= req.loc then why = "mapa diferente"
  elseif loc >= 0x01F0 then why = "fora do campo"
  elseif off1 >= 0x80 then why = "sem lider"
  elseif u8(A.CONTROL) ~= 1 then why = "em cutscene/menu"
  elseif (u8(A.SCENE_FLAGS) % 2) == 1 then why = "ja em batalha"
  elseif u8(A.PARTY) ~= req.m2 then why = "party diferente"
  else
    local dx = math.abs(u16(A.POS_X + off1) - req.x)
    local dy = math.abs(u16(A.POS_Y + off1) - req.y)
    if math.max(dx, dy) > K.NEAR_DIST + 0x200 then why = "longe" end
  end
  if why then
    emu.log("coop: recusei a batalha em dupla (" .. why .. ")")
    jointNote = "batalha do parceiro: SOLO para ele (" .. why .. ")"
    jointNoteUntil = frame + 300
    writeAck(req.id, 0)
    return
  end

  local id = req.id
  runInExec(function()
    -- revalida: o pedido pode ter sido cancelado enquanto esperavamos o callback
    local r = readReq()
    local data = nil
    if r and r.id == id and r.role == K.PEER then
      local fh = io.open(K.DIR .. "/joint_state_" .. K.PEER .. ".bin", "rb")
      if fh then data = fh:read("*a"); fh:close() end
    end
    if not data or #data == 0 then writeAck(id, 0); return end
    local ok, err = pcall(emu.loadSavestate, data)
    if not ok then
      emu.log("coop: falha ao carregar o estado da batalha: " .. tostring(err))
      writeAck(id, 0)
      return
    end
    lock = newLock(id, K.PEER)
    battleRunning = true               -- o estado foi gravado no instante em que a batalha comecava
    restoreLeader = true               -- depois da batalha, devolve a minha party (lider)
    autoReset(); autoTries = 0
    jointNote = "batalha EM DUPLA"
    jointNoteUntil = frame + 400
    emu.log("coop: batalha em dupla aceita, id " .. id)
    writeAck(id, 1)
  end)
end

-- Um frame no mapa-mundi. Devolve o texto de status.
-- ================================================================ PORTAO DE SAIDA (v11)
-- Todas as saidas do campo (tile de saida, warps de evento E0/E2) passam por
-- Field_SceneChangeTick ($C0:0C76) com Field_SceneFlags bit 7: o tick faz Fade_Brightness
-- cair de 15 ate 0 e SO ENTAO executa o warp. Enquanto o portao esta fechado, a cada frame
-- (antes do tick) deixamos Fade_Brightness em 1: o tick o leva a 0, volta sem warpar, e a tela
-- fica escura com o jogo rodando normalmente (sem travar a janela do emulador).
-- Quem espera publica gate_<papel>.txt: id|esperando|destino|personagem|onde|frame|mapa|END.
-- Libera quando o outro: esta esperando a MESMA saida (mesmo destino), ja esta no mapa de destino,
-- ou sumiu (arquivo parado 3 s). Uma saida DIFERENTE nao libera: os dois ficam no menu e cada um
-- pode voltar com B. No mapa-mundi o pedido e o modo 3 do bank $C2 (A numa entrada), seguro por
-- G.onWorld; o campo segue o fade do Field_SceneChangeTick (G.onTick).
function G.path(role) return K.DIR .. "/gate_" .. role .. ".txt" end

function G.where(loc)
  if lock or battleRunning then return 2 end            -- batalha
  if loc >= 0x01F0 and loc < 0x81F0 then return 1 end   -- mapa-mundi
  return 0                                              -- campo
end

function G.publish(loc)
  local f = io.open(G.path(K.ROLE), "w")
  if not f then return end
  f:write(string.format("%d|%d|%d|%d|%d|%d|%d|END", G.id, G.on and 1 or 0, G.dest,
    u8(A.PARTY), G.where(loc), frame, loc))
  f:close()
end

function G.readPeer()
  local f = io.open(G.path(K.PEER), "r")
  if not f then return nil end
  local line = f:read("*l")
  f:close()
  if not line or line:sub(-4) ~= "|END" then return nil end
  local v = {}
  for n in line:gmatch("(%-?%d+)|") do v[#v + 1] = tonumber(n) end
  if #v < 6 then return nil end
  return { id = v[1], waiting = (v[2] == 1), dest = v[3], lead = v[4], where = v[5], tick = v[6],
           loc = v[7] or -1 }
end

function G.name(id)
  return G.NAMES[id] or string.format("#%d", id or 0)
end

-- F10 faz o mesmo que o B (apoio, caso o controle nao chegue na leitura)
function G.keyB()
  local ok, k = pcall(emu.isKeyPressed, "F10")
  return ok and k == true
end

-- chamado em todo inputPolled, ANTES de congelar: guarda o que o jogador realmente apertou
function G.capture()
  local ok, inp = pcall(emu.getInput, 0, 0)
  G.pad = (ok and type(inp) == "table") and inp or nil
  if G.needRelease then                 -- depois de voltar: so devolve o controle quando soltar tudo
    local p = G.pad
    if (not p) or not (p.up or p.down or p.left or p.right or p.a or p.b or p.x or p.y) then
      G.needRelease = false
    end
  end
end

function G.worldLoc(loc) return loc >= 0x01F0 and loc < 0x81F0 end

-- fecha o portao (a saida aconteceu, foi cancelada ou o estado foi trocado)
function G.stop()
  G.on, G.go, G.world, G.fired = false, false, false, false
end

-- B: cancela a saida e volta so para o mapa onde estava
function G.cancel()
  if G.world then
    w8(0x1D, G.wBright)                             -- C2Scene_Brightness: a tela volta
    -- C2Scene_Mode ja esta em 1 (o gancho o trocou): a entrada so dispara de novo com A no tile
  else
    w8(A.SCENE_FLAGS, u8(A.SCENE_FLAGS) % 0x80)     -- tira o pedido de warp (bit 7)
    w8(G.FADE, 15)                                  -- a tela volta
    if (frame - G.ctrlOkAt) <= 90 then w8(A.CONTROL, 1) end   -- devolve o controle se um evento o tirou
  end
  G.stop()
  G.needRelease = true
end

-- roda no fim de cada frame (onFrame): detecta a saida, le o outro e decide se libera
function G.update(loc, settled)
  local world = G.worldLoc(loc)
  if G.on and G.world and not world then G.stop() end   -- saiu do mapa-mundi: a entrada aconteceu
  local warp = false
  if G.ON and settled then
    if world then
      warp = G.wHit or (G.on and G.world)           -- o gancho do mapa-mundi pediu (e segura ate liberar)
    else
      warp = (u8(A.SCENE_FLAGS) >= 0x80)
      if (not G.on) and (not warp) and u8(A.CONTROL) == 1 then G.ctrlOkAt = frame end
    end
  end
  G.wHit = false
  local p = G.readPeer()
  if p then
    if p.tick ~= G.peerTick then G.peerTick = p.tick; G.peerAt = frame end
    G.peer = p
  end
  local alive = G.peer ~= nil and (frame - G.peerAt) < 180
  if warp and not G.on then                         -- comecou uma saida
    G.on, G.go, G.t0 = true, false, frame
    G.id = G.id + 1
    G.world, G.fired, G.bReady = world, false, false
    G.dest = world and G.wDest or u16(G.DEST)
    G.canBack = world or ((frame - G.ctrlOkAt) <= 90)
  elseif (not warp) and G.on then                   -- a saida aconteceu (ou o estado foi trocado)
    G.stop()
  end
  if G.on and not G.go then
    local q = G.peer
    local mine = G.dest % 0x200
    if not alive then
      G.go = true                                   -- o outro sumiu
    elseif q.waiting and (q.dest % 0x200) == mine then
      G.go = true                                   -- os dois pediram a MESMA saida
    elseif (not q.waiting) and q.where ~= 2 and q.loc >= 0 and (q.loc % 0x200) == mine then
      G.go = true                                   -- o outro ja esta no mapa de destino
    end
    if not G.go then                                -- B: volta so para o mapa onde estava
      local b = (G.pad and G.pad.b) or G.keyB()
      if not b then
        G.bReady = true                             -- precisa soltar o B uma vez (nao cancela sem querer)
      elseif G.bReady then
        if G.canBack then G.cancel() else G.go = true end
      end
    end
  end
  G.publish(loc)
end

-- gancho em Field_SceneChangeTick (antes de a rotina rodar)
function G.onTick()
  if not G.ON then return end
  if u8(A.SCENE_FLAGS) < 0x80 then return end       -- nenhuma saida pedida
  if G.on and G.go then return end                  -- liberado: o warp segue
  if u8(G.FADE) <= 1 then w8(G.FADE, 1) end         -- segura a tela escura, sem warpar
end

-- gancho em C2Scene_MainLoop ($C2:23D3), logo antes de ler C2Scene_Mode. A entrada numa
-- casa/cidade do mapa-mundi e o modo 3 (A em cima de uma entrada da ListA). Em vez de deixar
-- o modo 3 rodar (ele escurece e sai), seguramos o jogo no modo 1 (andando livre, boneco
-- parado pelo congelamento do input) com a tela escura, e devolvemos o modo 3 quando liberar.
function G.onWorld()
  if not G.ON then return end
  if G.on and G.world then
    if G.go then                                    -- liberado: devolve o pedido de entrada
      if not G.fired then
        G.fired = true
        w16(0x1B32, G.wOff)                         -- C2Scene_Unk1B32: entrada da ListA (o jogo a limpa)
        w8(0x1D, G.wBright)                         -- brilho de volta: o fade normal de saida toca
        w8(W.MODE, 3)
      end
    else                                            -- esperando: fica no mapa, escuro
      if u8(W.MODE) == 3 then w8(W.MODE, 1) end
      w8(0x1D, 1)
    end
    return
  end
  if u8(W.MODE) ~= 3 then return end
  local off = u16(0x1B32)
  if off >= 0x8000 then return end                  -- sem entrada (C2Scene_NoEntry)
  local loc = u16(0x7E00 + off + 3) % 0x200         -- C2Scene_ListAEntry.Loc ($7E:7E00 = WRAM 0x7E00)
  if loc == 0x1FF then return end                   -- sem local (e um script): nao e uma saida
  G.wDest, G.wOff, G.wHit = loc, off, true
  G.wBright = u8(0x1D)
  if G.wBright < 8 then G.wBright = 15 end
  w8(W.MODE, 1)
  w8(0x1D, 1)
end

-- ---- desenho do menu
function G.rect(x, y, w, h, color, fill)
  pcall(emu.drawRectangle, x, y, w, h, color, fill and true or false)
end

function G.line(x1, y1, x2, y2, color)
  pcall(emu.drawLine, math.floor(x1 + 0.5), math.floor(y1 + 0.5),
        math.floor(x2 + 0.5), math.floor(y2 + 0.5), color)
end

function G.str(x, y, s, color)
  pcall(emu.drawString, x + 1, y + 1, s, 0x081030, 0xFF000000)
  pcall(emu.drawString, x, y, s, color, 0xFF000000)
end

function G.draw()
  if (not G.world) and u8(G.FADE) > 7 then return end   -- ainda clareado: espera escurecer um pouco
  local W_, H_ = 176, 88
  local x0 = (256 - W_) // 2
  local y0 = 8 + (224 - H_) // 2                    -- +8: overscan do Mesen
  local t = frame - G.t0
  local pi2 = math.pi * 2

  -- janela no estilo das janelas do jogo: degrade azul e borda clara
  for i = 0, H_ - 1 do
    local k = i / (H_ - 1)
    local r = math.floor(0x0C + (0x22 - 0x0C) * k)
    local g = math.floor(0x18 + (0x4A - 0x18) * k)
    local b = math.floor(0x58 + (0xA8 - 0x58) * k)
    G.rect(x0, y0 + i, W_, 1, r * 65536 + g * 256 + b, true)
  end
  G.rect(x0 - 2, y0 - 2, W_ + 4, H_ + 4, 0x10102C, false)
  G.rect(x0 - 1, y0 - 1, W_ + 2, H_ + 2, 0xF0F0F8, false)
  G.rect(x0 + 1, y0 + 1, W_ - 2, H_ - 2, 0x6878C8, false)

  -- titulo
  local me = (K.ROLE == "p1") and 1 or 2
  local other = 3 - me
  local title = "AGUARDANDO JOGADOR " .. other
  G.str(x0 + (W_ - #title * 6) // 2, y0 + 6, title, 0xFFFFFF)
  G.rect(x0 + 6, y0 + 18, W_ - 12, 1, 0x4A5CB0, true)
  local run = W_ - 12 - 28                          -- brilho que vai e volta, como a carga do portal
  local pos = (t * 2) % (run * 2)
  if pos > run then pos = run * 2 - pos end
  G.rect(x0 + 6 + pos, y0 + 18, 28, 1, 0xF8E070, true)

  -- relogio que volta no tempo
  local cx, cy, R = x0 + 31, y0 + 52, 18
  local px, py
  for k = 0, 24 do
    local a = k * pi2 / 24
    local qx, qy = cx + math.cos(a) * R, cy + math.sin(a) * R
    if px then G.line(px, py, qx, qy, 0xF0F0F8) end
    px, py = qx, qy
  end
  for h = 0, 11 do
    local a = h * math.pi / 6
    local r1 = (h % 3 == 0) and (R - 6) or (R - 3)
    G.line(cx + math.cos(a) * r1, cy + math.sin(a) * r1,
           cx + math.cos(a) * (R - 1), cy + math.sin(a) * (R - 1), 0xB8C4F8)
  end
  local am = -(t / 360) * pi2 - math.pi / 2         -- ponteiro dos minutos: 6 s por volta, ao contrario
  local ah = -(t / 4320) * pi2 - math.pi / 2
  G.line(cx, cy, cx + math.cos(ah) * 9, cy + math.sin(ah) * 9, 0xFFFFFF)
  G.line(cx, cy, cx + math.cos(am) * 14, cy + math.sin(am) * 14, 0xF8D048)
  G.rect(cx - 1, cy - 1, 3, 3, 0xF8D048, true)
  for i = 1, 5 do                                   -- fagulhas girando em volta
    local a = t * (0.03 + i * 0.011) + i * 1.3
    local rr = R + 4 + (i % 2) * 3
    G.rect(math.floor(cx + math.cos(a) * rr), math.floor(cy + math.sin(a) * rr), 1, 1,
           (i % 2 == 0) and 0x78E8F8 or 0xFFFFFF, true)
  end
  local secs = t // 60
  G.str(cx - 15, cy + R + 4, string.format("%02d:%02d", (secs // 60) % 100, secs % 60), 0xB8C4F8)

  -- os dois jogadores
  local q = G.peer
  local dots = string.rep(".", (t // 20) % 4)
  for n = 1, 2 do
    local ry = y0 + 24 + (n - 1) * 25
    local rx = x0 + 62
    local mine = (n == me)
    local lead = mine and u8(A.PARTY) or (q and q.lead or -1)
    local ready, stat
    if mine then
      ready, stat = true, "NA SAIDA"
    elseif q and q.waiting then
      ready = (q.dest % 0x200) == (G.dest % 0x200)
      stat = ready and "NA SAIDA" or "EM OUTRA SAIDA"
    else
      ready = false
      local w = q and q.where or 0
      stat = ((w == 2) and "EM BATALHA" or (w == 1) and "MAPA-MUNDI" or "EXPLORANDO") .. dots
    end
    local blink = (t // 20) % 2 == 0
    G.rect(rx, ry + 1, 5, 5, ready and 0x60E880 or (blink and 0xF8D048 or 0x786830), true)
    G.str(rx + 10, ry, string.format("J%d  %s", n, G.name(lead)), 0xFFFFFF)
    G.str(rx + 10, ry + 10, stat, ready and 0x7CF08C or 0xB8C4F8)
  end

  -- botao B: voltar so para o mapa onde estava (cutscene: nao ha como voltar, vira "ir agora")
  local label = G.canBack and "VOLTAR AO MAPA" or "IR AGORA"
  local bx, by = x0 + 62, y0 + H_ - 15
  G.rect(bx, by, 9, 9, 0xF8D048, true)
  G.rect(bx, by, 9, 9, 0x10102C, false)
  pcall(emu.drawString, bx + 2, by + 1, "B", 0x10102C, 0xFF000000)
  G.str(bx + 14, by + 1, label, 0xFFFFFF)
end

local function worldFrame(fr, loc, settled)
  local lead, m1 = findWorldTasks()
  wLeadRec = lead
  local mode     = u8(W.MODE)
  local leaderId = u8(A.PARTY)
  local m2Id     = u8(A.PARTY + 1)

  if not wLogged then
    wLogged = true
    emu.log(string.format("coop mapa-mundi: loc %03X lider %s membro1 %s handlers %s",
      loc, tostring(lead), tostring(m1), dumpHandlers()))
    emu.log("coop passaros: tarefas animadas (slot:handler) " .. dumpSpriteTasks())
  end

  -- publica o meu lider
  if settled and lead then
    wSeq = wSeq + 1
    local dh, dv = cloudOffset()
    local drift, wave = findCloudTasks()
    writeWorldState({
      seq = wSeq, loc = loc,
      x = u16(lead + W.SPRX), y = u16(lead + W.SPRY),
      fp = wLeadFp, fb = wLeadFb,
      leader = leaderId, m2 = m2Id, mode = mode,
      idle = (u8(W.IDLE) >= K.IDLE_AT) and 1 or 0,
      dh = dh, dv = dv,
      drift = drift and u16(drift + W.VAR22) or -1,
      wave = wave and u16(wave + W.VAR22) or -1,
      enter = wEnter or 0,
    })
    writeBirds(wSeq, loc)   -- v7: os dois publicam; so quem NAO manda le
  end

  -- le o outro jogador
  local p = readWorldPeer()
  if p then
    if p.seq ~= wPeerSeq then
      wPeerSeq = p.seq; wPeerAt = fr
      -- guarda o ultimo quadro "normal" (andando/parado em pe) do outro lider
      if p.idle == 0 and p.fp ~= 0 then wGoodFp, wGoodFb = p.fp, p.fb end
    end
    wPeer = p
  end
  local fresh = wPeer ~= nil and (fr - wPeerAt) < 120

  local function hide(msg)
    wHide = m1
    wDispX, wDispY = nil, nil
    return msg
  end

  if not settled then return "carregando..." end
  if not lead then
    return "sem tarefa do lider (handlers: " .. dumpHandlers() .. ")"
  end
  if not m1 then return "sem membro 2 na party" end
  if not fresh then return hide("aguardando o outro jogador") end
  if (wPeer.loc % 0x200) ~= (loc % 0x200) then
    return hide("outro jogador em outro mapa")
  end
  if wPeer.leader == leaderId then
    return hide("mesmo lider nas duas janelas (volte ao campo e troque)")
  end
  if wPeer.leader ~= m2Id then return hide("party diferente") end

  -- suaviza: o lider anda 1 pixel por frame, mas a leitura do arquivo do outro
  -- emulador chega com ritmo irregular (0, 1 ou 2 pixels). Andando no maximo
  -- 1 pixel por frame na direcao do alvo o movimento fica uniforme.
  local tx, ty = wPeer.x, wPeer.y
  if (not wDispX) or math.abs(tx - wDispX) > 16 or math.abs(ty - wDispY) > 16 then
    wDispX, wDispY = tx, ty
  else
    wDispX = wDispX + math.max(-1, math.min(1, tx - wDispX))
    wDispY = wDispY + math.max(-1, math.min(1, ty - wDispY))
  end

  -- Quando o outro lider entra na animacao de "parado" (~4 s sem andar) o quadro
  -- dele usa tiles do slot 0; troca pelo quadro equivalente da animacao $A3 (slot 1).
  -- Se nao der, mostra o ultimo quadro normal (em pe, na mesma direcao).
  local fp, fb = wPeer.fp, wPeer.fb
  local tag = ""
  if wPeer.idle == 1 then
    if idleMap == nil and idleMapInfo == "nao montado" then buildIdleMap() end
    local mapped = idleMap and idleMap[wPeer.fp]
    if mapped then
      fp, fb = mapped, wPeer.fb       -- o mesmo quadro da animacao, do slot 1
      tag = " idle:ok"
    else
      fp, fb = wGoodFp, wGoodFb       -- sem mapa: fica em pe
      tag = " idle:em pe (" .. idleMapInfo .. ")"
    end
  end
  wApply = { rec = m1, x = wDispX, y = wDispY, fp = fp, fb = fb }
  -- nuvem/passaros: segue quem chegou DEPOIS no mapa-mundi; quem ja estava la nao e tocado
  local wh = worldHost(wPeer.enter)
  if wh ~= K.ROLE then
    tag = tag .. syncClouds(wPeer) .. syncBirds(wPeer)
  else
    tag = tag .. " (referencia)"
  end
  return string.format("sincronizado (outro em %d,%d)%s", wPeer.x, wPeer.y, tag)
end

local function onFrame()
  frame = frame + 1
  press = nil
  applyPeer, hideM2, npcApply, npcSkip = nil, false, nil, nil
  wApply, wHide = nil, nil
  if wSaved then                       -- devolve a posicao propria do membro
    if u16(wSaved.rec) == W.H_MEMBER then
      w16(wSaved.rec + W.SPRX, wSaved.x)
      w16(wSaved.rec + W.SPRY, wSaved.y)
    end
    wSaved = nil
  end

  -- seguranca: so depois que o campo voltou (a flag de batalha pedida so cai la)
  if soloSaved and not battleRunning and (u8(A.SCENE_FLAGS) % 2) == 0 then soloRestorePartner() end

  if not K.IO_OK then
    text(2, "coop: ative I/O nos scripts")
    return
  end

  -- Aguarda o jogo sair da tela inicial e chegar a um campo controlavel
  -- com dois personagens. A partir dai, a sincronizacao fica ativa.
  if not coopStarted then
    local loc = u16(A.LOC_ID)
    local leader = u8(A.PARTY)
    local member2 = u8(A.PARTY + 1)
    local slot1 = u8(A.SLOT_LEADER)
    local slot2 = u8(A.SLOT_MEMBER2)
    local ready = loc < 0x01F0 and u8(A.CONTROL) == 1
      and leader < 7 and member2 < 7 and leader ~= member2
      and slot1 < 0x80 and slot2 < 0x80 and slot1 ~= slot2
    if not ready then
      -- aviso de vida: mostra que o script carregou enquanto o jogo ainda esta na
      -- abertura / titulo / menu (so some quando o coop comeca a sincronizar)
      text(2, string.format("coop %s | %s", K.ROLE, Spec.banner()))
      text(14, string.format("loc %03X ctrl %d party %d/%d", loc, u8(A.CONTROL), leader, member2))
      return
    end
    coopStarted, coopStartedAt = true, frame
  end
  local settled = (frame - coopStartedAt) > 20
  G.update(u16(A.LOC_ID), settled)       -- portao de saida: publica e le o outro

  -- batalha em dupla em andamento: o lockstep (lockPoll) manda em tudo
  if lock then
    autoReset()
    lockDraw()
    if Chat.draw then Chat.draw() end
    return
  end
  if settled then jointPoll() end        -- lado convidado: pode carregar o estado do outro

  -- esperando o outro na saida: so o menu aparece (o resto do coop fica quieto)
  if G.on and not G.go then
    autoReset()
    G.draw()
    if Chat.draw then Chat.draw() end
    return
  end

  local loc      = u16(A.LOC_ID)
  local ctrl     = u8(A.CONTROL)
  local inBattle = (u8(A.SCENE_FLAGS) % 2) == 1
  local field    = loc < 0x01F0
  local off1     = u8(A.SLOT_LEADER)
  local off2     = u8(A.SLOT_MEMBER2)
  local leaderId = u8(A.PARTY)
  local m2Id     = soloSaved and soloSaved[1] or u8(A.PARTY + 1)   -- (batalha solo: valor real)
  -- party mudou na memoria mas o jogo ainda nao aplicou (falta abrir/fechar o menu)
  local pending  = (u8(A.CACHE) ~= leaderId)

  -- MAPA-MUNDI: cena do bank $C2 (Loc_Id $01F0-$81EF). Tem logica propria.
  if loc >= 0x01F0 and loc < 0x81F0 then
    hostRole, lastLoc, lastPeerLoc = nil, nil, nil  -- ao voltar ao campo, reavalia o dono
    if not wEnter and settled then wEnter = nowSec() end
    local st = worldFrame(frame, loc, settled)
    text(2, string.format("coop %s | mapa-mundi: %s", K.ROLE, st))
    text(14, string.format("loc %03X modo %d lider %d", loc, u8(W.MODE), leaderId))
    if Chat.draw then Chat.draw() end
    return
  end

  wEnter = nil   -- saiu do mapa-mundi: na proxima entrada marca a hora de novo

  -- 1) le o outro jogador
  local p = readPeer()
  if p then
    if p.seq ~= peerSeq then peerSeq = p.seq; peerChangedAt = frame end
    peer = p
  end
  local fresh = peer ~= nil and (frame - peerChangedAt) < 120 and peer.busy ~= 1

  -- 1b) AUTORIDADE DO CENARIO: quem ja estava no mapa primeiro manda nos NPCs/
  -- eventos; quem entra depois so espelha. (Antes o P1 sempre mandava, entao se o
  -- P2 estava no mapa com um evento rodando e o P1 entrava, o P1 reiniciava o
  -- cenario e puxava o P2 de volta para a tela dele.)
  -- o que o outro diz sobre quem manda (so vale se ele esta fresco e neste mapa)
  local peerLoc = (fresh and peer) and peer.loc or nil     -- arquivo velho nao conta
  local theirs = nil
  if peerLoc == loc then
    if peer.host == 1 then theirs = "p1" elseif peer.host == 2 then theirs = "p2" end
  end
  if settled then
    if loc ~= lastLoc then
      -- eu troquei de mapa: se o outro ja esta aqui, ele e o dono do cenario
      lastLoc = loc
      hostRole = (peerLoc == loc) and K.PEER or nil
    elseif peerLoc == loc and lastPeerLoc ~= loc then
      -- o outro apareceu no mapa onde eu estava: eu sou o dono, a nao ser que
      -- ele ja se declare dono (acontece se eu perdi o sinal dele por um instante)
      hostRole = hostRole or theirs or K.ROLE
    elseif peerLoc ~= loc then
      hostRole = nil                  -- ele saiu (ou ainda nao chegou)
    end
    lastPeerLoc = peerLoc
  end
  -- se as duas janelas discordarem (entraram juntas), o P1 desempata
  local host
  if hostRole and theirs and hostRole ~= theirs then host = "p1"
  else host = hostRole or theirs end
  local myClaim = (hostRole == "p1" and 1) or (hostRole == "p2" and 2) or 0

  -- 2) publica o meu lider (so quando a party esta aplicada)
  if settled and field and off1 < 0x80 and not pending then
    seq = seq + 1
    writeMine({
      seq = seq, loc = loc,
      x = u16(A.POS_X + off1), y = u16(A.POS_Y + off1),
      facing = u8(A.FACING + off1), row = u8(A.ROW + off1),
      col = u8(A.COL + off1), timer = u8(A.TIMER + off1),
      mode = u8(A.MODE + off1), ctrl = ctrl,
      leader = leaderId, m2 = m2Id,
      plo = u8(A.PRIO_LO + off1), phi = u8(A.PRIO_HI + off1),
      host = myClaim,
    })
    -- so publica os NPCs quem manda no cenario (ou quem esta sozinho)
    if K.NPC_SYNC and host ~= K.PEER then publishNpcs(loc, seq) end
  end

  -- 3) mostra o outro jogador como membro 2 (so no mesmo mapa, em exploracao livre)
  local status = "aguardando o outro jogador"
  local autoRunning = (K.ROLE == "p2" or restoreLeader) and pending and autoTries < K.MAX_TRIES
                      and (autoPhase > 0)

  if not settled then
    status = "carregando..."
  elseif autoRunning then
    -- o menu esta sendo aberto/fechado sozinho: nao mexe em nada ate terminar
    autoStep(false)
    status = string.format("aplicando party (menu auto, tentativa %d)", autoTries + 1)
  elseif fresh then
    if peer.loc ~= loc then
      status = "outro jogador em outro mapa"
      hideM2 = (off2 < 0x80)          -- ele nao esta aqui: nao mostra o membro 2
    elseif not field or ctrl == 0 or inBattle then
      status = "pausado (cutscene/batalha)"
    elseif off2 >= 0x80 then
      status = "sem membro 2 na party"
    elseif (K.ROLE == "p2" or restoreLeader) and peer.leader == leaderId then
      -- as duas janelas tem o mesmo lider: o P2 passa o 2o personagem para a frente
      w8(A.PARTY, m2Id)
      w8(A.PARTY + 1, leaderId)
      autoReset()
      hideM2 = true
      status = "trocando party..."
    elseif pending then
      hideM2 = true
      if (K.ROLE == "p2" or restoreLeader) and autoTries < K.MAX_TRIES then
        autoStep(true)
        status = "preparando menu automatico..."
      else
        status = "abra e feche o menu do jogo"
      end
    elseif peer.leader ~= m2Id then
      status = "party diferente"
      hideM2 = true
    else
      autoTries = 0
      restoreLeader = nil
      writeObj(off2, peer)   -- vale para a logica; o gancho repete antes de desenhar
      applyPeer = peer
      status = "sincronizado"
      if K.NPC_SYNC and host == K.PEER then
        local npcs = readNpcs(K.PEER)
        if npcs and npcs.loc == loc then
          npcSkip = charSlotSet()
          npcApply = npcs.objs
          for off, d in pairs(npcs.objs) do
            if npcMatches(off, d, npcSkip) then writeObj(off, d) end
          end
          status = string.format("sincronizado (npcs %d)", npcs.count)
        end
      end
    end
  elseif field and off2 < 0x80 then
    hideM2 = true                     -- ainda sem sinal do outro jogador
  end

  text(2, string.format("coop %s | %s", K.ROLE, status))
  text(14, string.format("loc %03X ctrl %d slots %02X/%02X lider %d dono %s",
    loc, ctrl, off1, off2, leaderId, tostring(host)))
  if jointNote and frame < jointNoteUntil then text(38, jointNote) end
  if lockNote and frame < lockNoteUntil then text(50, lockNote) end
  if Chat.draw then Chat.draw() end
end

emu.addEventCallback(onFrame, emu.eventType.endFrame)
emu.addEventCallback(onInputPolled, emu.eventType.inputPolled)
do
  local hooks = {
    { onCalcStart,   K.HOOK_CALC_START,   "ganchos de desenho" },
    { onCalcEnd,     K.HOOK_CALC_END,     "ganchos de desenho" },
    { onSprAdd,      K.HOOK_SPRADD,       "gancho do mapa-mundi" },
    { onBattleEnter, K.HOOK_BATTLE_ENTER, "ganchos da batalha" },
    { onBattleExit,  K.HOOK_BATTLE_EXIT,  "ganchos da batalha" },
    { onBattleBack,  K.HOOK_BATTLE_BACK,  "gancho de retorno da batalha" },
    { G.onTick,      G.HOOK,            "gancho do portao de saida" },
    { G.onWorld,     G.HOOK_WORLD,      "gancho do portao do mapa-mundi" },
  }
  for _, h in ipairs(hooks) do
    local ok, err = pcall(emu.addMemoryCallback, h[1], emu.callbackType.exec,
                          h[2], h[2], emu.cpuType.snes)
    if not ok then emu.log("coop: " .. h[3] .. " falhou: " .. tostring(err)) end
  end
end
G.publish(0)   -- zera o meu arquivo do portao (sobra de uma sessao anterior)
emu.log("coop " .. K.ROLE .. " carregado")
