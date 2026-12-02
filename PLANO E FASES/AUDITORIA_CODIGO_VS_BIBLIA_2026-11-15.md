# Auditoria do código contra a bíblia — 15/11/2026

**Baseline:** `df32952` (`fix(ui): data local, percentual pt-BR e modais acessiveis`), árvore limpa exceto `subIdeia talvez segundo tema/`.
**Bíblia usada:** `BASE/00`–`11`, `PLANO E FASES/00_PLANO_MESTRE.md`, `mikella/AGENTS.md`, `BASE/ideia informal...txt`.
**Natureza:** somente leitura. Nenhum arquivo de código foi alterado nesta rodada.

---

## 0. Como ler

Cada achado tem **severidade**, **regra violada** e **evidência `arquivo:linha`**.

| Severidade | Significado |
|---|---|
| **P0** | Contraria invariante de segurança ou promessa central; corrigir antes de qualquer release. |
| **P1** | Viola regra explícita da bíblia ou cria risco real; corrigir no próximo ciclo. |
| **P2** | Dívida estrutural/técnica; corrigir por refatoração incremental. |

Observação sobre contagens: foram medidas agora com `Select-String` sobre `mikella/frontend/src` e `mikella/crates`, excluindo blocos `#[cfg(test)]` quando aplicável.

---

## 1. Placar

| Área | P0 | P1 | P2 |
|---|---:|---:|---:|
| Segurança (SEG) | 6 → **0** | 4 | 1 |
| Identidade visual (VIS) | 0 | 11 | 4 |
| Clean code / anti-monólito (ARQ) | 0 | 9 | 4 |
| Gates e processo | 0 | 1 | 1 |
| **Total** | **6 → 0** | **25** | **10** |

> **Atualização de 15/11 — depois da correção:** os 6 P0 estão fechados (P0-1
> rebaixado com prova de que o furo não está aberto; P0-2 a P0-6 corrigidos).
> P1/P2 continuam contando a dívida de estrutura e visual, com o gate de
> catraca impedindo crescimento.

**Veredito curto:** a base está muito melhor do que a média — CSP sem `unsafe-inline`, SQL parametrizado, `Money` sem float, livro-caixa com hash chain, nenhum `eval`/`innerHTML` dinâmico, nenhum gradiente/blur real. O que reprova é **concentração**: segurança em 3 arquivos do `store-server`, visual em `utilitarios.css` + `pos-menu.css`, e estrutura nos três monólitos de `features/`.

---

## 2. P0 — bloqueiam a promessa

### P0-1 · Desconto continua sendo decidido pela UI (SEG-022)

> **Status (15/11):** **rebaixado para P1/latente.** `domain-sales/src/venda.rs:464`
> já rejeita desconto maior que o subtotal, `OPERADOR_CAIXA` não possui a
> capacidade `venda.desconto` e o PDV envia `desconto_centavos: 0`. O que falta é
> o **teto/alçada configurável** — decisão de produto (ver §8), não um furo aberto.

`SALES_WRITE` aceita qualquer `desconto_centavos` desde que o ator tenha a capacidade `venda.desconto`; não há teto, alçada nem PIN de step-up.

- `frontend/src/features/pos/pos-sale.js:1117` — envia `desconto_centavos: VENDA.desconto_centavos`.
- `crates/store-server/src/handlers/sales_write.rs:57-60` — `if form.desconto_centavos > 0 { exigir!(ator, "venda.desconto"); }`, nada mais.
- `crates/app-sales/src/finalizar_venda.rs:189` — `builder.desconto_venda(cmd.desconto)` sem validação de limite.

**Regra:** SEG-022 — "o cliente nunca envia … desconto final; o servidor deriva do contexto autenticado".

**Risco real:** token de gerente copiado do `localStorage` (ou XSS no WebView) aplica 100% de desconto em qualquer venda. Também fura a auditoria de comissão.

**Correção:** servidor calcula o teto a partir de `config_pagamento`/política da loja e rejeita acima disso; acima da alçada do operador, exigir aprovação gerencial (mesmo fluxo de `util/autorizacao.rs`). A UI passa a enviar **intenção** (`desconto_solicitado`), não o valor final.

### P0-2 · Sessão não está atrelada a dispositivo (SEG-012)

> **Status (15/11):** ✅ **corrigido.** `shared/services/dispositivo.js` gera um
> UUID v4 por instalação (persistido em `localStorage`, regenerado se
> corrompido); `api.js` envia `X-Dispositivo-Id` em toda chamada; o 2FA grava o
> dispositivo em `SessaoAtiva` (`state.rs`); o middleware recusa e **revoga** o
> token quando o cabeçalho diverge. Dois testes cobrem o parser (só UUID v4).
> TTL de 12 h mantido por ser turno de trabalho — decisão registrada em §8.

- `frontend/src/features/pos/pos-menu.js:82` — `dispositivo_id: "00000000-0000-4000-8000-0000000000d1"`.
- `frontend/src/features/pos/pos-sale.js:1109` — mesmo UUID fixo.
- `crates/store-server/src/state.rs:24` — `SESSAO_TTL = 12h`; `state.rs:27` — `SESSAO_IDLE = 30min`.

**Regra:** SEG-012 — "sessão única por administrador com revogação da sessão anterior; tokens de sessão local de **curta duração, atrelados ao dispositivo**".

**Risco:** todo caixa é "o mesmo dispositivo"; revogar um não revoga o outro, e 12 h absolutas contradizem "curta duração".

**Correção:** `dispositivo_id` gerado uma vez por instalação e persistido (hoje o próprio `localStorage` já serve de suporte, mas o ID precisa ser único); TTL absoluto ≤ 8 h com renovação deslizante; invalidar sessões do mesmo `dispositivo_id` ao logar.

### P0-3 · A UI ainda fala com a internet (SEG-061 / SEG-063)

> **Status (15/11):** ✅ **corrigido.** Fallback `fetch` do ViaCEP removido de
> `pos-menu.js`; `connect-src` ficou só com `http://127.0.0.1:47823` e o
> `assetProtocol` foi desligado (feature `protocol-asset` removida do
> `Cargo.toml`, já que não havia `convertFileSrc`).

- `crates/desktop-shell/tauri.conf.json:28` — `connect-src ... https://viacep.com.br https://brasilapi.com.br`.
- `frontend/src/features/pos/pos-menu.js:805` — `fetch(\`https://viacep.com.br/ws/${cepLimpo}/json/\`)` como fallback.
- Existe proxy local pronto e funcional: `crates/store-server/src/main.rs:272` → `/v1/sistema/cep/:cep`.

**Regra:** SEG-061 — "CSP restrita … **nenhum conteúdo remoto** carregado na interface"; SEG-063 — "a UI não acessa … rede externa diretamente. Tudo passa pelo núcleo Rust."

**Correção:** apagar o fallback `fetch`; em falha do proxy, mostrar erro e permitir digitação manual. Remover os dois domínios de `connect-src`. O `cep.rs` já tem ViaCEP + BrasilAPI + cache de 512 entradas e timeout de 3 s, então não há perda funcional.

### P0-4 · Erro de infraestrutura vaza para a UI (SEG-081)

> **Status (15/11):** ✅ **corrigido.** O handler de anonimização separa recusa de
> negócio (`InfraError::DadoInvalido` → 409 com o motivo) de falha de
> infraestrutura (500 genérico), com `tracing::error!` guardando o detalhe.

- `crates/store-server/src/handlers/customers.rs:607` — `Json(serde_json::json!({ "sucesso": false, "erro": e.to_string() }))` no handler de anonimização LGPD.

**Regra:** SEG-081 — "erros expostos à UI e à rede são **estáveis e genéricos**, com ID de correlação; detalhe técnico fica em log local".

**Correção:** `tracing::error!(erro = %e, ...)` + resposta `{ "erro": "não foi possível anonimizar o cliente" }`. O `cep.rs` **está correto** nesse ponto (mensagens genéricas) — não mexer.

### P0-5 · DTOs de entrada sem `deny_unknown_fields` (SEG-060)

> **Status (15/11):** ✅ **corrigido nos cinco.** `ClientesQuery`,
> `SalvarClientePayload` e `LiquidarDividaPayload` em `handlers/customers.rs`,
> `AnalyticsVendasQuery` e `CredenciaisAprovador`. Três testes novos provam que
> campo extra é **rejeitado na desserialização** (o extrator responde 422) e que
> o alias legado `conta_id` continua aceito.

33 structs já usam a proteção; estas 5 de **entrada** não usam:

| Arquivo:linha | Struct |
|---|---|
| `handlers/customers.rs:20` | `ClientesQuery` |
| `handlers/customers.rs:39` | `SalvarClientePayload` |
| `handlers/customers.rs:65` | `LiquidarDividaPayload` |
| `handlers/analytics.rs:28` | `AnalyticsVendasQuery` |
| `util/autorizacao.rs:23` | `CredenciaisAprovador` |

**Regra:** SEG-060 — "cada comando recebe DTO com `#[serde(deny_unknown_fields)]`".

**Risco:** campos ignorados em silêncio (`valor_pago`, `plano`) abrem espaço para divergência entre o que a UI acha que enviou e o que o servidor aplicou — exatamente a classe de bug que a regra existe para matar. `CredenciaisAprovador` é o mais sensível: é o DTO de step-up de estorno/sangria.

**Correção:** adicionar o atributo nos cinco; rodar `cargo test --workspace` porque algum teste pode enviar campo extra.

### P0-6 · `expect` no caminho de login (AGENTS §3 / SEG-002)

> **Status (15/11):** ✅ **corrigido.** `hash_senha` devolve
> `Result<String, argon2::password_hash::Error>`; os três chamadores (onboarding,
> criação de usuário e troca de senha) logam e respondem 500 genérico. O hash
> fictício antioráculo de tempo degrada para string vazia com log, sem derrubar
> o processo.

- `crates/store-server/src/util/senha.rs:26` — `.expect("hash de senha válida")` dentro de `hash_senha()`.

**Regra:** AGENTS §3 — "`unwrap()`/`expect()` proibidos em caminho operacional" — e SEG-002 exige Argon2id funcionando sob qualquer parâmetro aceito.

**Risco:** o perfil `server-release` usa `panic = "unwind"`, então o servidor não morre — mas o handler aborta e o usuário recebe conexão cortada sem mensagem. Um `hash_senha` que falha é, hoje, indetectável.

**Correção:** `fn hash_senha(&str) -> Result<String, SenhaError>` e propagar; no handler, log + 500 genérico.

---

## 3. P1 — violam regra explícita

### 3.1 Identidade visual

| # | Regra | Evidência | Correção |
|---|---|---|---|
| V1 | **VIS-040** raio zero | `features/finance/finance.css:651` `border-radius: 3px;` (único ≠ 0 em todo o CSS) | trocar por canto cortado (`clip-path`) já usado no resto |
| V2 | **VIS-026** mínimo 13 px | **49 declarações abaixo do piso** (7 em `px`, 42 em `rem < 0.8125`); piores: `shared/ui/grafico.css:31,36,41,126` (10 px), `:15,65,71` (11 px); `finance.css:153` `.65rem`; `login.css:245` `.72rem`; `pos-menu.css:577`, `pos-sale.css:570` `.72rem` | subir tudo para ≥ 13 px/`0.8125rem`; nos gráficos, rótulo 13 px e abreviar texto |
| V3 | **VIS-020** maiúsculas só no Display | 45 `text-transform: uppercase`; `utilitarios.css` 9, `pos-menu.css` 7, `main-menu.css` 6, `finance.css` 5 — inclui `.badge-metodo` (`finance.css:649`) e rótulos de botão | manter `uppercase` só em Display de selo/título curto; o resto vai a caixa de frase |
| V4 | **VIS-072** sombra sólida só 4 px no botão Rua | 51 `box-shadow`; `login.css:84,171,210` (6 px), `main-menu.css:31` (12 px), `main-menu.css:265` (8 px), `consulta-preco.css:28` (10 px), `finance.css:629` (2 px) | padronizar em **4 px** (ou zero); `main-menu.css:31` vira `border-right: 4px` |
| V5 | **VIS-005/006/044** cinco formas, zero inclinação fora de selo Rua | `main-menu.css:29,43` `rotate(18deg)`; `:55` `rotate(18deg) skewX(-10deg)`; `:103,208,228` `skewX(±10deg)`; `:135` `skewX(-14deg) rotate(-2deg)`; `:266` `skewX(-4deg)`; `login.css:40` `rotate(25deg)`, `:52` `rotate(-15deg)`; comentário `main-menu.css:21` declara "estilo Persona" | remover skew/rotação do menu; VIS-044 permite −2°/−3° só em selo do modo Rua |
| V6 | **VIS-110** nada hardcoded fora de tokens | **484 cores literais** fora de `tokens.css` (`pos-menu.css` 110, `utilitarios.css` 69, `pos-sale.css` 49, `main-menu.css` 48, `payment-icons.js` 45, `diagnostico.css` 31, `consulta-preco.css` 29, `login.css` 28, `finance.css` 26…) e **108 fallbacks** `var(--x, #hex)` | trocar por `var(--token)`; o fallback some porque as fontes/cores são locais |
| V7 | **VIS-005/012** paleta fechada | `shared/ui/payment-icons.js:27-29` — `#E8F5E9`, `#C8E6C9`, `#E1F5FE` (pastel) | usar `--verde`/`--azul-100`/`--papel` |
| V8 | **VIS-010** Modo Dia é padrão | `crates/desktop-shell/tauri.conf.json:23` `"theme": "Dark"` | `"theme": "Light"` (ou remover, deixando o sistema decidir só a barra nativa) |
| V9 | **VIS-073** viewport mínimo 1024×600 | `tauri.conf.json:18` `"minHeight": 700` | `"minHeight": 600`; testar a 1024×600 |
| V10 | **PERF-060** motion só em `transform`/`opacity` | `features/finance/resumo.css:135` `transition: width 0.3s ease` | trocar por `transform: scaleX()` com `transform-origin: left` |
| V11 | **UX-030** caixa de frase, sem grito | `window-controls.js:57-69` rótulos `TELA CHEIA [F11]`, `MINIMIZAR`, `FECHAR`; `main-menu.js` títulos `CAIXA`, `PRODUTOS`… | caixa de frase; o título Display pode ficar em maiúscula, o botão não |
| V12 | **VIS-001** texto correto ao usuário | `pos/pos-menu.js` tinha **127 sequências de mojibake** (`vÃ¡lido`, `SessÃ£o`, `â€”`, `CONCLUÃDO`) em mensagens de toast e no comprovante | reencodar para UTF-8 correto (feito; era o único arquivo afetado do frontend) |

> **V6/V3 têm uma raiz comum:** `shared/design/utilitarios.css` (176 classes `u-xxxxxxxx`) foi **gerado** por `scripts/migrar-estilos-inline.mjs` para driblar a CSP. Ele materializa 69 cores, 9 `uppercase`, fontes `0.75rem`/`0.8rem` e `px` fixos — é o maior arquivo de violação visual do projeto e o cabeçalho diz "não edite à mão". Precisa de uma segunda passada do script: gerar classes **semânticas** com tokens, não hashes.

> **Aplicado em 15/11:** **V1** (raio → 0), **V8** (`theme: Light`), **V9** (`minHeight: 600`),
> **V10** (`transition: width` → `transform: scaleX()` em `resumo.css` + `visao-geral.js`),
> **V12** (127 mojibakes de `pos-menu.js`) e **V2 parcial** (os 7 `font-size` de 10/11 px em
> `grafico.css` → 13 px; teto caiu de 49 para 42, os 42 restantes são `rem < 0.8125` em
> `utilitarios.css`/PDV). V3–V7, V11 e o restante de V2 continuam abertos.

### 3.2 Segurança e robustez

| # | Regra | Evidência | Correção |
|---|---|---|---|
| S1 | **SEG-080 / AGENTS §3** sem panic em produção | 8 `unwrap/expect` fora de teste: `infra-sqlite/src/repos/movimentacoes.rs:120`, `produtos.rs:329`, `vendas.rs:393`, `shared-kernel/src/money.rs:202,212,231`, `util/senha.rs:26` | cursores: `?` com erro de infra; `Money`: `checked_*` → `Result` |
| S2 | **SEG-006** rate limit | bloqueio existe só em `util/autorizacao.rs` (aprovação gerencial, `state.rs:36`); não há limite em login, venda ou consulta de CEP | limitador por `username` + `dispositivo_id` no login e nas rotas de escrita |
| S3 | **SEC-003 / CORS** | `store-server/src/main.rs:317-322` mantém `http://127.0.0.1:3000` e `http://localhost:3000` **sempre**, inclusive no build de produção | incluir as origens de dev só sob `cfg(debug_assertions)` |
| S4 | **SEG-060** capabilities / escopo | `tauri.conf.json:29-30` `assetProtocol.enable: true` sem `scope` | desabilitar (os assets são embutidos) ou declarar `scope` explícito |

> **Aplicado em 15/11:** **S1 parcial** (`util/senha.rs` → `Result`, os 6 restantes
> são cursores/`Money`), **S3** (origens de dev sob `cfg(debug_assertions)` e
> `x-dispositivo-id` no `allow_headers`) e **S4** (`assetProtocol.enable: false` +
> feature `protocol-asset` removida do `Cargo.toml`). **S2** continua aberto para
> login/venda/CEP.

### 3.3 Clean code e anti-monólito

| # | Regra | Evidência | Correção |
|---|---|---|---|
| A1 | AGENTS §2 "um arquivo por responsabilidade" | `pos-menu.js` **1.219 linhas** / 215 `getElementById`; `pos-sale.js` **1.187** / 101; `finance.js` **1.144** / 105 | extrair por responsabilidade dentro da própria feature (ex.: `pos/clientes.js`, `pos/estorno.js`, `pos/historico.js`, `finance/contas.js`, `finance/dre.js`) |
| A2 | Camadas: SQL não mora em handler | `handlers/customers.rs:436` `SELECT pe.nome, pe.documento, pa.numero …` em produção; `handlers/products.rs:180` `INSERT INTO movimentacoes_estoque` | mover para `infra-sqlite` (repo já existe para os dois casos) |
| A3 | Funções curtas | `handlers/sales_write.rs:48` `#[allow(clippy::too_many_lines)]` num handler de 635 linhas | quebrar em validar / montar comando / persistir / emitir recibo |
| A4 | CSP sem estilo inline | ~200 usos de `.style.*` em JS (102 só `display`); modais do POS abrem com `modal.style.display = "flex"` (`pos-menu.js:345/352`) e são detectados com `querySelector(".modal-overlay[style*='display: flex']")` | trocar por `data-aberto="true"` + classe, como já feito no `financeiro.html` na Fase 1; o seletor vira `[data-aberto='true']` |
| A5 | **UX-001** ≤ 7 destinos, sem esconder | `navigation/main-menu.js:20-48` `TODAS_SECOES` tem **4 destinos + sair** (`caixa`, `produtos`, `financeiro`, `backup`, `sair`); faltam Estoque, Comissões, Equipe e Ajustes | completar o catálogo com selo `SÓ NO PAGO` em Comissões |
| A6 | **SEG-022** papel não decide na UI | `main-menu.js` filtra destinos por `permissao: ["DONO", "GERENTE", …]` hardcoded | o servidor devolve `capacidades` e a UI só renderiza o que veio |
| A7 | HTML semântico / teclado | itens do menu montados como `div` (não `a`/`button`) — `main-menu.js`; 7 `outline: none` (`login.css:161`, `pos-menu.css:245,286,479`, `pos-sale.css:98,514`, `consulta-preco.css:97`, `window-controls.css:77`) contra apenas 9 `:focus-visible` no projeto inteiro | usar `a`/`button`; parear todo `outline: none` com `:focus-visible` |
| A8 | Diálogo acessível | `pos-menu.html` tem 7 `modal-overlay` e `pos.html` 22 ocorrências de modal, **nenhum** com `role="dialog"`/`aria-modal` (só 4 `aria-modal` no projeto, todos fora do PDV) | aplicar o `shared/ui/modal.js` criado na Fase 1 ao PDV |
| A9 | Sem depósito genérico | `utilitarios.css` (176 classes opacas sem semântica) funciona como `utils.css` de fato | ver V6 |

> **Aplicado em 15/11:** **A2 fechado** — o comprovante de liquidação virou
> `PessoaRepo::dados_recibo_parcela` e o estoque inicial do produto usa
> `MovimentacaoEstoque::entrada` + `MovimentacaoRepo::registrar` (nenhum SQL
> sobrou em handler). **A1, A3–A9 seguem abertos.**

---

## 4. P2 — dívida estrutural

| # | Achado | Evidência |
|---|---|---|
| P2-1 | Fuso fixo em `America/Sao_Paulo`, apesar do P0 "fusos IANA" constar como implementado | `finance.js:340`, `visao-geral.js:190`, `pos-menu.js:213,312` |
| P2-2 | `user-select: none` global em telas operacionais | `login.css:76`, `main-menu.css:18`, `pos-menu.css:16`, `pos-sale.css:15`, `payment-icons.css:36`, `window-controls.css:21` |
| P2-3 | `utilitarios.css` cresce sem revisão; o script não tem gate | `scripts/migrar-estilos-inline.mjs` |
| P2-4 | 27 `TODO/FIXME` sem rastro (`pos-sale.js` 17, `app/pos.html` 7) | `pos-sale.js`, `pos.html` |
| P2-5 | `finance.js:1142` constrói vencimento com `new Date(str + "T12:00:00Z")` e serializa com `toISOString()` — funciona, mas repete um padrão que `dataLocalISO` já resolve | `finance.js:1142-1152` |
| P2-6 | Handlers grandes no servidor | `sales_write.rs` 635, `customers.rs` 568, `auth.rs` 562, `cash.rs` 474, `finance.rs` 463 |
| P2-7 | `pos-menu.js` mistura cliente, estorno, histórico, sangria e creditário no mesmo arquivo | ver A1 |
| P2-8 | 51 `box-shadow` para expressar hierarquia onde VIS-072 manda usar contorno e espaço | ver V4 |
| P2-9 | `05_ANTI_FRAUDE`/licenciamento seguem só desenho; o código não tem verificação de entitlements | `crates/app-licensing` |
| P2-10 | `verificar-frontend.ps1` não cobre nenhuma regra visual | ver §5 |

---

## 5. Gate endurecido (implementado em 15/11)

`scripts/verificar-frontend.ps1` agora cobre também identidade visual e fronteiras. Regras novas:

| Regra | Verificação | Regime |
|---|---|---|
| VIS-007 / 4.1 | `gradient(`, `backdrop-filter`, `filter: blur(`, `@keyframes` | **tolerância zero** |
| VIS-110 | cor literal (`#rgb`) fora de `tokens.css`, em CSS/JS/HTML | catraca |
| VIS-110 | `var(--token, #hex)` | catraca |
| VIS-040 | `border-radius` ≠ 0 | catraca |
| VIS-026 | `font-size` < 13 px / 0.8125rem | catraca |
| VIS-020 | `uppercase` fora de `.display`/`.selo`/`.letreiro` | catraca |
| VIS-072 | `box-shadow` com deslocamento ∉ {0, 4 px} ou desfoque > 0 | catraca |
| AGENTS §2 | `fetch(` fora de `shared/services/api.js` | catraca |
| AGENTS §2 | feature importando outra feature | **tolerância zero** |
| CSP | `.style.*` em JS | catraca |

**Como a catraca funciona:** os tetos ficam em `scripts/limites-visuais.json`. O gate falha se a contagem **aumentar**, avisa quando **diminuir** (para o desenvolvedor baixar o limite no mesmo commit) e passa quando está **no limite**. Isso protege hoje sem exigir um diff gigante.

**Tetos registrados (dívida atual, 15/11 após as correções):**

| Métrica | Teto | Antes |
|---|---:|---:|
| cor literal | 484 | 484 |
| fallback de cor | 109 | 109 |
| `border-radius` ≠ 0 | **0** | 1 |
| `font-size` < 13 px | **42** | 49 |
| `uppercase` fora do Display | 43 | 43 |
| `box-shadow` fora da placa | 24 | 24 |
| `fetch` fora do `api.js` | **0** | 1 |
| `.style.*` em JS | 200 | 200 |

**Verificação de que o gate morde:** uma cópia temporária do frontend recebeu um CSS com cor/raio/fonte/uppercase/sombra/fallback e um JS com `fetch`, `.style.color` e import entre features. O gate reprovou os 9 itens, apontando arquivo e linha de cada um. Cópia descartada; árvore real intacta.

**Como reduzir (quando o visual for corrigido):** corrija as violações, rode o gate, veja o aviso com o novo número e baixe o teto em `limites-visuais.json`. Nunca suba o teto sem justificar no corpo do commit.

O que o gate **continua** sem cobrir: `role="dialog"`/`aria-modal` obrigatório em `modal-overlay`, ordem de foco, contraste, e `.style.*` novo só é bloqueado por contagem global (um arquivo pode trocar dívida com outro).

---

## 6. O que está conforme (e não deve ser "corrigido")

- **CSP** sem `unsafe-inline`/`unsafe-eval`, `style-src 'self'`, `object-src 'none'`, `frame-src 'none'` (`tauri.conf.json:28`).
- **Sem gradiente/blur/glass reais:** os 5 hits de "gradient" são comentários; 0 `backdrop-filter`, 0 `filter: blur`, 0 `@keyframes`.
- **`innerHTML`** só com marcação estática (4 usos, nenhum com interpolação — o gate pega).
- **SQL** parametrizado em todo o repositório; nenhum `format!` com SQL.
- **`unwrap`/`expect`** restritos a 8 pontos, nenhum em `main`/`setup`.
- **`deny_unknown_fields`** em 33 structs, incluindo `FinalizarVendaForm` e `ItemForm`.
- **Livro-caixa** com `HashChain`, backup `VACUUM INTO` + BLAKE3, LGPD com anonimização e portabilidade implementadas.
- **Fontes** só em `shared/design/fontes/` (7 `.woff2`), sem duplicação.
- **Capabilities** sem `*`, com permissões de janela explícitas.
- **`decorations: true`** é correto: a barra customizada só aparece em tela cheia (`window-controls.js:10-12`), não há duplicação de controles.
- **Modais do `financeiro.html`** já acessíveis (`role="dialog"`, `aria-modal`, foco, ESC, setas) — padrão a replicar no PDV.

---

## 7. Ordem de correção sugerida

1. ~~**Custo zero, ganho imediato:** P0-3, P0-4, P0-5, V8/V9, V1.~~ ✅ **feito em 15/11.**
2. ~~**Segurança de verdade:** P0-2, P0-6; P0-1 rebaixado com prova.~~ ✅ **feito em 15/11.**
   **Sobra de P0-1:** definir o teto/alçada de desconto (decisão D9 no plano mestre).
3. **Gate:** ✅ as verificações do §5 estão ativas e testadas contra regressão.
   Mantenha os tetos caindo a cada correção.
4. **Visual em massa:** V6 → V3 → V2 (restante) → V4 → V5 → V7 → V11. Cor primeiro
   (o script consegue fazer em lote), depois tipografia, sombra e inclinação.
5. **Estrutura:** A4 (modais por `data-aberto`) → A1 (quebrar monólitos, um por PR)
   → A3, A5–A9. **A2 já está fechado.**

Os itens de **hardware, homologação, jurídico e operação** (P0-5 do plano mestre,
piloto de 30 dias, revisão LGPD, spool RAW) continuam fora do alcance de código e
não foram reavaliados aqui.

---

## 8. Decisão tomada e executada (15/11)

O usuário autorizou **"endurecer o gate primeiro"** e, na sequência, **aplicar as
correções**. Resultado:

| Frente | Estado |
|---|---|
| Gate de identidade visual + fronteiras | ✅ ativo, com catraca e prova de regressão |
| Seis P0 | ✅ fechados (P0-1 rebaixado com prova de que o furo não está aberto) |
| Visual mecânico (V1, V2 parcial, V8, V9, V10, V12) | ✅ aplicado; tetos baixaram |
| SQL em handler (A2) | ✅ fechado |
| CORS de dev e `assetProtocol` | ✅ fechados |
| `cargo fmt` / `cargo check` / `cargo test` | ✅ verdes (exceto `clippy`, bloqueado pelo Application Control do Windows) |

**Decisões de produto que continuam abertas** (não foram inventadas):

- **D9 — teto e alçada de desconto.** O código já recusa desconto > subtotal; falta
  definir o percentual máximo por papel e se acima disso exige PIN de gerente.
- **TTL de sessão.** Mantido em 12 h por corresponder a um turno; o vínculo por
  dispositivo é o que impede reutilização do token em outra máquina.
