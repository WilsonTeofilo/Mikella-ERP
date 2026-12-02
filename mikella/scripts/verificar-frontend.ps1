<#
.SYNOPSIS
    Guarda automatizado do frontend do Mikella ERP.

.DESCRIPTION
    Falha quando uma pagina HTML volta a virar monolito ou quando uma
    referencia de asset deixa de existir. Regras verificadas:

    1. Nenhum bloco <style> inline com mais de 400 caracteres.
    2. Nenhum <script> inline (sem atributo src).
    3. Nenhum handler inline on*= (onclick, onchange, onsubmit, ...).
    4. Todo href/src relativo aponta para um arquivo existente.
    5. Nenhuma pasta de fontes duplicada fora de shared/design/fontes.
    6. Nenhum `innerHTML` montado com interpolacao de dado dinamico
       (XSS armazenado — SEC-008), inclusive template literal multi-linha.
    7. Nenhum `style=` montado dentro de string/template JS (CSP style-src).
    8. Todo modulo JS referenciado passa em `node --check` (se node existir).

    Identidade visual (BASE/08) e fronteiras (BASE/03):

    9.  Nenhum gradiente, backdrop-filter, `filter: blur` nem `@keyframes`
        em CSS (VIS-007 / 4.1). Tolerancia zero.
    10. Nenhuma cor literal fora de `shared/design/tokens.css` (VIS-110).
    11. Nenhum `var(--token, #hex)` — fallback de cor esconde token errado.
    12. Nenhum `border-radius` diferente de zero (VIS-040).
    13. Nenhum `font-size` abaixo de 13 px / 0.8125rem (VIS-026).
    14. `text-transform: uppercase` so em Display (classe display/selo/letreiro)
        (VIS-020).
    15. `box-shadow` so com deslocamento 0 ou 4 px e desfoque zero (VIS-072).
    16. `fetch(` so em shared/services/api.js (AGENTS §2).
    17. Nenhuma feature importa outra feature (AGENTS §2, fronteiras).
    18. `.style.*` em JS nao cresce (CSP style-src; usar classe + data-*).

    As regras 10 a 18 tem divida acumulada. Elas usam **catraca**: a contagem
    atual fica em `scripts/limites-visuais.json` e o script falha apenas se o
    numero AUMENTAR. Corrigir e sempre permitido; criar violacao nova, nao.
    Ao limpar violacoes, reduza o limite no mesmo commit.

.PARAMETER Raiz
    Pasta de origem do frontend. Padrao: ../frontend/src relativo ao script.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts/verificar-frontend.ps1
#>
[CmdletBinding()]
param(
    [string]$Raiz
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $Raiz) { $Raiz = Join-Path $scriptDir '..\frontend\src' }
$Raiz = (Resolve-Path $Raiz).Path

$limiteCssInline = 400
$falhas = New-Object System.Collections.Generic.List[string]

function Registrar-Falha([string]$msg) {
    $script:falhas.Add($msg)
    Write-Host "FALHA  $msg" -ForegroundColor Red
}

function Registrar-Ok([string]$msg) {
    Write-Host "ok     $msg" -ForegroundColor DarkGray
}

Write-Host "Verificando frontend em: $Raiz" -ForegroundColor Cyan

$htmls = Get-ChildItem -Path $Raiz -Recurse -File -Filter *.html
$modulos = Get-ChildItem -Path $Raiz -Recurse -File -Include *.js -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\node_modules\\' }

foreach ($arquivo in $htmls) {
    $rel = $arquivo.FullName.Substring($Raiz.Length).TrimStart('\')
    $texto = Get-Content -LiteralPath $arquivo.FullName -Raw

    # 1) blocos <style> inline (bloqueados pela CSP SEC-009)
    foreach ($m in [regex]::Matches($texto, '(?s)<style[^>]*>(.*?)</style>')) {
        Registrar-Falha "$rel tem bloco <style> inline. A CSP do desktop não permite; mova para features/<feature>/*.css."
    }

    # 1b) atributos style= inline (style-src 'self' sem 'unsafe-inline')
    foreach ($m in [regex]::Matches($texto, '\sstyle\s*=')) {
        Registrar-Falha "$rel usa atributo style= inline (bloqueado pela CSP). Use uma classe em *.css."
    }

    # 2) scripts inline
    foreach ($m in [regex]::Matches($texto, '(?s)<script(?![^>]*\bsrc=)[^>]*>(.*?)</script>')) {
        if ($m.Groups[1].Value.Trim().Length -gt 0) {
            Registrar-Falha "$rel tem <script> inline. Extraia para um modulo em features/ ou shared/."
        }
    }

    # 3) handlers inline
    foreach ($m in [regex]::Matches($texto, '\son[a-z]+\s*=')) {
        Registrar-Falha "$rel usa handler inline '$($m.Value.Trim())'. Use addEventListener no modulo da feature."
    }

    # 4) referencias relativas
    foreach ($m in [regex]::Matches($texto, '(?:href|src)="([^"]+)"')) {
        $url = $m.Groups[1].Value
        if ($url -match '^(https?:|#|data:|mailto:)') { continue }
        $caminhoLimpo = ($url -split '[?#]')[0]
        $alvo = Join-Path $arquivo.DirectoryName $caminhoLimpo
        if (-not (Test-Path -LiteralPath $alvo)) {
            Registrar-Falha "$rel referencia asset inexistente: $url"
        }
    }

    Registrar-Ok "$rel"
}

# 5) fontes duplicadas
$pastasFontes = Get-ChildItem -Path $Raiz -Recurse -Directory -Filter fontes -ErrorAction SilentlyContinue
if ($pastasFontes.Count -gt 1) {
    $locais = ($pastasFontes | ForEach-Object { $_.FullName.Substring($Raiz.Length).TrimStart('\') }) -join ', '
    Registrar-Falha "fontes duplicadas em: $locais (mantenha apenas shared/design/fontes)."
}

# 6) innerHTML com dado dinamico (XSS armazenado — SEC-008)
foreach ($modulo in $modulos) {
    $linhas = Get-Content -LiteralPath $modulo.FullName
    for ($i = 0; $i -lt $linhas.Count; $i++) {
        $linha = $linhas[$i]
        if ($linha -match 'innerHTML\s*=' -and ($linha -match '\$\{' -or $linha -match '\+')) {
            Registrar-Falha "$($modulo.Name):$($i + 1) atribui innerHTML com interpolacao/concatencao. Use textContent/createElement (SEC-008)."
        }

        # Template literal multi-linha: olha a janela do statement inteiro.
        if ($linha -match 'innerHTML\s*=') {
            $fim = [Math]::Min($i + 12, $linhas.Count - 1)
            $janela = ($linhas[$i..$fim] -join "`n")
            if ($janela -match '\$\{') {
                Registrar-Falha "$($modulo.Name):$($i + 1) monta innerHTML com template multi-linha e interpolacao. Use createElement/textContent (SEC-008)."
            }
        }

        if ($linha -match 'data-[a-z-]+\s*=\s*[''"][^''"]*\$\{') {
            Registrar-Falha "$($modulo.Name):$($i + 1) monta atributo data-* com interpolacao. Guarde o objeto em closure (SEC-008)."
        }
        if ($linha -match '\.style\.cssText\s*=|setAttribute\(\s*[''"]style[''"]') {
            Registrar-Falha "$($modulo.Name):$($i + 1) define style via cssText/setAttribute (bloqueado pela CSP). Use classList ou propriedades .style.x."
        }
        # style="..." dentro de template literal JS tambem fura a CSP.
        if ($linha -match '\sstyle\s*=\s*["'']') {
            Registrar-Falha "$($modulo.Name):$($i + 1) injeta atributo style= dentro de string/template. Use classe em *.css (CSP style-src 'self')."
        }
    }
}

# 7) sintaxe dos modulos JS
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
    $temp = Join-Path ([System.IO.Path]::GetTempPath()) ("mikella-syntax-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    try {
        foreach ($modulo in $modulos) {
            $copia = Join-Path $temp ($modulo.BaseName + '-' + [guid]::NewGuid().ToString('N').Substring(0,6) + '.mjs')
            Copy-Item -LiteralPath $modulo.FullName -Destination $copia -Force
            $saida = & node --check $copia 2>&1
            if ($LASTEXITCODE -ne 0) {
                Registrar-Falha "sintaxe JS invalida em $($modulo.Name): $saida"
            }
            Remove-Item -LiteralPath $copia -Force
        }
        Registrar-Ok "sintaxe de $($modulos.Count) modulo(s) JS"
    }
    finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
else {
    Write-Host "aviso  node nao encontrado; verificacao de sintaxe JS ignorada." -ForegroundColor Yellow
}

# ─────────────────────────────────────────────────────────────────────────────
# 8) Identidade visual (BASE/08) e fronteiras de feature (BASE/03)
# ─────────────────────────────────────────────────────────────────────────────

function Remover-ComentariosCss([string]$texto) {
    # Troca cada comentario por quebras de linha para preservar a numeracao.
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $texto.Length) {
        if ($i + 1 -lt $texto.Length -and $texto[$i] -eq [char]'/' -and $texto[$i + 1] -eq [char]'*') {
            $fim = $texto.IndexOf('*/', $i + 2)
            if ($fim -lt 0) { $fim = $texto.Length - 2 }
            $trecho = $texto.Substring($i, ($fim + 2) - $i)
            [void]$sb.Append(($trecho -replace '[^\n]', ''))
            $i = $fim + 2
        }
        else {
            [void]$sb.Append($texto[$i])
            $i++
        }
    }
    return $sb.ToString()
}

function Obter-Linha([string]$texto, [int]$indice) {
    $antes = $texto.Substring(0, $indice)
    return (([regex]::Matches($antes, "`n")).Count + 1)
}

function Remover-ComentariosJs([string]$texto) {
    # Bloco /* */ e comentario de linha //, sem tocar em "https://".
    $semBloco = Remover-ComentariosCss $texto
    return [regex]::Replace($semBloco, '(?m)(^|[ \t])//[^\n]*', '$1')
}

function Obter-Seletor([string]$texto, [int]$indice) {
    $antes = $texto.Substring(0, $indice)
    $fecha = $antes.LastIndexOf('}')
    $trecho = if ($fecha -ge 0) { $antes.Substring($fecha + 1) } else { $antes }
    $abre = $trecho.LastIndexOf('{')
    if ($abre -ge 0) { return $trecho.Substring(0, $abre).Trim() }
    return ''
}

function Numero-Invariante([string]$valor) {
    return [double]::Parse($valor, [System.Globalization.CultureInfo]::InvariantCulture)
}

$script:amostras = @{}
function Registrar-Amostra([string]$chave, [string]$texto) {
    if (-not $script:amostras.ContainsKey($chave)) {
        $script:amostras[$chave] = New-Object System.Collections.Generic.List[string]
    }
    if ($script:amostras[$chave].Count -lt 4) { $script:amostras[$chave].Add($texto) }
}

function Amostra-De([string]$chave) {
    if (-not $script:amostras.ContainsKey($chave) -or $script:amostras[$chave].Count -eq 0) {
        return 'sem amostra'
    }
    return ($script:amostras[$chave] -join ', ')
}

function Testar-Catraca([string]$chave, [int]$atual, [string]$descricao) {
    $limite = 0
    if ($script:limites.ContainsKey($chave)) { $limite = $script:limites[$chave] }
    if ($atual -gt $limite) {
        Registrar-Falha "${descricao}: $atual ocorrencia(s), limite $limite em scripts/limites-visuais.json (ex.: $(Amostra-De $chave)). Remova a violacao ou justifique o novo limite no mesmo commit."
    }
    elseif ($atual -lt $limite) {
        Write-Host "aviso  $descricao melhorou ($atual, era $limite). Reduza o limite em scripts/limites-visuais.json." -ForegroundColor Yellow
    }
}

$arquivoLimites = Join-Path $scriptDir 'limites-visuais.json'
$script:limites = @{}
if (Test-Path -LiteralPath $arquivoLimites) {
    try {
        $jsonLimites = Get-Content -LiteralPath $arquivoLimites -Raw | ConvertFrom-Json
        foreach ($prop in $jsonLimites.limites.PSObject.Properties) {
            $script:limites[$prop.Name] = [int]$prop.Value
        }
    }
    catch {
        Registrar-Falha "scripts/limites-visuais.json invalido: $($_.Exception.Message)"
    }
}
else {
    Registrar-Falha "scripts/limites-visuais.json nao encontrado; a catraca visual nao pode ser aplicada."
}

# 9) zero tolerancia: gradiente, blur, chapa de vidro e animacao declarada
$csss = Get-ChildItem -Path $Raiz -Recurse -File -Filter *.css
foreach ($arquivo in $csss) {
    $rel = $arquivo.FullName.Substring($Raiz.Length).TrimStart('\')
    $css = Remover-ComentariosCss (Get-Content -LiteralPath $arquivo.FullName -Raw)
    if ($css -match '(?i)\b(?:repeating-)?(?:linear|radial|conic)-gradient\s*\(|backdrop-filter\s*:|filter\s*:[^;}]*\bblur\s*\(|@keyframes\s') {
        Registrar-Falha "$rel usa gradiente, blur ou @keyframes. A identidade e chapada (VIS-007, BASE/08 4.1)."
    }
}

# 10) a 15) metricas visuais
$corLiteral = 0
$fallbackToken = 0
$raioNaoZero = 0
$fonteAbaixoDoPiso = 0
$maiusculaForaDeDisplay = 0
$sombraForaDoPadrao = 0

foreach ($arquivo in $csss) {
    $rel = $arquivo.FullName.Substring($Raiz.Length).TrimStart('\')
    $css = Remover-ComentariosCss (Get-Content -LiteralPath $arquivo.FullName -Raw)

    # VIS-110 — cor literal (tokens.css e a fonte da verdade)
    if ($arquivo.Name -ne 'tokens.css') {
        foreach ($m in [regex]::Matches($css, '#[0-9a-fA-F]{3,8}\b')) {
            $corLiteral++
            Registrar-Amostra 'corLiteral' "$rel`:$(Obter-Linha $css $m.Index) $($m.Value)"
        }
    }

    # fallback de token esconde o token errado
    foreach ($m in [regex]::Matches($css, 'var\(\s*--[A-Za-z0-9-]+\s*,\s*#[0-9a-fA-F]{3,8}\s*\)')) {
        $fallbackToken++
        Registrar-Amostra 'fallbackDeToken' "$rel`:$(Obter-Linha $css $m.Index)"
    }

    # VIS-040 — raio zero
    foreach ($m in [regex]::Matches($css, 'border-radius\s*:\s*([^;}]+)')) {
        $valor = ($m.Groups[1].Value -replace '(?i)!important', '' -replace '\s+', ' ').Trim()
        if ($valor -match '^0(?:px)?(?:\s+0(?:px)?){0,3}$') { continue }
        $raioNaoZero++
        Registrar-Amostra 'raioDeBorda' "$rel`:$(Obter-Linha $css $m.Index) $valor"
    }

    # VIS-026 — piso tipografico de 13 px
    foreach ($m in [regex]::Matches($css, 'font-size\s*:\s*([^;}]+)')) {
        $valor = ($m.Groups[1].Value -replace '\s+', '').Trim()
        $abaixo = $false
        if ($valor -match '^(-?[0-9.]+)px$') {
            if ((Numero-Invariante $Matches[1]) -lt 13) { $abaixo = $true }
        }
        elseif ($valor -match '^(-?[0-9.]+)(?:rem|em)$') {
            if ((Numero-Invariante $Matches[1]) -lt 0.8125) { $abaixo = $true }
        }
        if ($abaixo) {
            $fonteAbaixoDoPiso++
            Registrar-Amostra 'fonteAbaixoDoPiso' "$rel`:$(Obter-Linha $css $m.Index) $valor"
        }
    }

    # VIS-020 — maiuscula so no Display
    foreach ($m in [regex]::Matches($css, 'text-transform\s*:\s*uppercase')) {
        $seletor = Obter-Seletor $css $m.Index
        if ($seletor -match '(?i)display|selo|letreiro') { continue }
        $maiusculaForaDeDisplay++
        Registrar-Amostra 'maiusculasForaDeDisplay' "$rel`:$(Obter-Linha $css $m.Index) $seletor"
    }

    # VIS-072 — placa solida de 4 px, sem desfoque
    foreach ($m in [regex]::Matches($css, 'box-shadow\s*:\s*([^;}]+)')) {
        $valor = ($m.Groups[1].Value -replace '\s+', ' ').Trim()
        if ($valor -match '^none$') { continue }
        $numeros = [regex]::Matches($valor, '-?[0-9]+(?:\.[0-9]+)?px')
        if ($numeros.Count -lt 2) { continue }
        $x = Numero-Invariante ($numeros[0].Value -replace 'px', '')
        $y = Numero-Invariante ($numeros[1].Value -replace 'px', '')
        $desfoque = 0
        if ($numeros.Count -ge 3) { $desfoque = Numero-Invariante ($numeros[2].Value -replace 'px', '') }
        if (($x -ne 0 -and $x -ne 4) -or ($y -ne 0 -and $y -ne 4) -or $desfoque -ne 0) {
            $sombraForaDoPadrao++
            Registrar-Amostra 'sombraForaDoPadrao' "$rel`:$(Obter-Linha $css $m.Index) $valor"
        }
    }
}

# cor literal tambem em JS e HTML (SVG de pagamento, estilos pontuais)
foreach ($arquivo in @($modulos) + @($htmls)) {
    $rel = $arquivo.FullName.Substring($Raiz.Length).TrimStart('\')
    $texto = Remover-ComentariosJs (Get-Content -LiteralPath $arquivo.FullName -Raw)
    foreach ($m in [regex]::Matches($texto, '#[0-9a-fA-F]{3,8}\b')) {
        $corLiteral++
        Registrar-Amostra 'corLiteral' "$rel`:$(Obter-Linha $texto $m.Index) $($m.Value)"
    }
}

# 16) e 17) fronteiras: fetch unico e feature nao importa feature
$estiloDiretoEmJs = 0
$fetchForaDoApi = 0
$importEntreFeatures = 0

foreach ($modulo in $modulos) {
    $rel = $modulo.FullName.Substring($Raiz.Length).TrimStart('\')
    $texto = Remover-ComentariosJs (Get-Content -LiteralPath $modulo.FullName -Raw)

    foreach ($m in [regex]::Matches($texto, '\.style\.[A-Za-z]+')) {
        $estiloDiretoEmJs++
        Registrar-Amostra 'estiloDiretoEmJs' "$rel`:$(Obter-Linha $texto $m.Index)"
    }

    if ($rel -notmatch '^shared[\\/]services[\\/]api\.js$') {
        foreach ($m in [regex]::Matches($texto, '\bfetch\s*\(')) {
            $fetchForaDoApi++
            Registrar-Amostra 'fetchForaDoApi' "$rel`:$(Obter-Linha $texto $m.Index)"
        }
    }

    $featureAtual = $null
    if ($rel -match '^features[\\/]([^\\/]+)[\\/]') { $featureAtual = $Matches[1] }

    foreach ($m in [regex]::Matches($texto, 'from\s+["'']([^"'']+)["'']')) {
        $alvo = $m.Groups[1].Value
        try {
            $destino = [System.IO.Path]::GetFullPath((Join-Path $modulo.DirectoryName $alvo))
        }
        catch { continue }
        if (-not $destino.StartsWith($Raiz, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $destinoRel = $destino.Substring($Raiz.Length).TrimStart('\')
        if ($destinoRel -notmatch '^features[\\/]([^\\/]+)[\\/]') { continue }
        $featureAlvo = $Matches[1]
        if ($featureAtual -eq $featureAlvo) { continue }
        $importEntreFeatures++
        Registrar-Amostra 'importEntreFeatures' "$rel`:$(Obter-Linha $texto $m.Index) -> $destinoRel"
    }
}

Testar-Catraca 'corLiteral' $corLiteral 'cor literal fora de tokens.css (VIS-110)'
Testar-Catraca 'fallbackDeToken' $fallbackToken 'fallback de cor em var(--token, #hex)'
Testar-Catraca 'raioDeBorda' $raioNaoZero 'border-radius diferente de zero (VIS-040)'
Testar-Catraca 'fonteAbaixoDoPiso' $fonteAbaixoDoPiso 'font-size abaixo de 13 px (VIS-026)'
Testar-Catraca 'maiusculasForaDeDisplay' $maiusculaForaDeDisplay 'text-transform uppercase fora do Display (VIS-020)'
Testar-Catraca 'sombraForaDoPadrao' $sombraForaDoPadrao 'box-shadow fora da placa de 4 px (VIS-072)'
Testar-Catraca 'fetchForaDoApi' $fetchForaDoApi 'fetch fora de shared/services/api.js'
Testar-Catraca 'estiloDiretoEmJs' $estiloDiretoEmJs 'uso de .style.* em JS (CSP style-src)'

Registrar-Ok ("catraca: cor {0} | fallback {1} | raio {2} | fonte {3} | maiuscula {4} | sombra {5} | fetch {6} | .style {7}" -f `
        $corLiteral, $fallbackToken, $raioNaoZero, $fonteAbaixoDoPiso, $maiusculaForaDeDisplay, $sombraForaDoPadrao, $fetchForaDoApi, $estiloDiretoEmJs)

if ($importEntreFeatures -gt 0) {
    Registrar-Falha "import entre features: $importEntreFeatures ocorrencia(s) (ex.: $(Amostra-De 'importEntreFeatures')). Cada feature so importa shared/ (AGENTS §2)."
}
else {
    Registrar-Ok "nenhuma feature importa outra feature"
}

Write-Host ""
if ($falhas.Count -gt 0) {
    Write-Host "Frontend REPROVADO: $($falhas.Count) problema(s)." -ForegroundColor Red
    exit 1
}

Write-Host "Frontend aprovado: sem monolitos, sem handlers inline, referencias OK," -ForegroundColor Green
Write-Host "identidade visual dentro da catraca (scripts/limites-visuais.json)." -ForegroundColor Green
exit 0
