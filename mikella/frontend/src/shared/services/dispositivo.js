/**
 * Identidade persistente do terminal (PDV).
 *
 * Cada instalação recebe um UUID v4 gerado localmente e guardado no
 * `localStorage`. Ele não identifica a pessoa — identifica o **computador**,
 * para que a sessão aberta no caixa fique vinculada ao dispositivo que a
 * abriu (SEG-012) e para que o backend recuse um token usado em outra máquina.
 *
 * O valor é lido no `api.js` (cabeçalho `X-Dispositivo-Id`) e no payload de
 * abertura de caixa. Nunca use UUID fixo: se dois terminais compartilham o
 * mesmo identificador, o vínculo deixa de proteger qualquer coisa.
 */

const CHAVE = "mikella_dispositivo_id";

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function uuidValido(valor) {
  return typeof valor === "string" && UUID_V4.test(valor);
}

function gerarUuid() {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
    return crypto.randomUUID();
  }
  // Fallback RFC 4122 v4 para WebView sem `randomUUID` (WebKitGTK antigo).
  const bytes = new Uint8Array(16);
  if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < bytes.length; i += 1) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((b) => b.toString(16).padStart(2, "0"));
  return [
    hex.slice(0, 4).join(""),
    hex.slice(4, 6).join(""),
    hex.slice(6, 8).join(""),
    hex.slice(8, 10).join(""),
    hex.slice(10, 16).join(""),
  ].join("-");
}

/**
 * Devolve o identificador deste terminal, criando e persistindo na primeira
 * chamada. Se o valor guardado estiver corrompido, é substituído.
 */
export function obterDispositivoId() {
  let guardado = null;
  try {
    guardado = localStorage.getItem(CHAVE);
  } catch {
    guardado = null;
  }
  if (uuidValido(guardado)) return guardado;

  const novo = gerarUuid();
  try {
    localStorage.setItem(CHAVE, novo);
  } catch {
    // Modo privado sem storage: o ID vale só para esta execução.
  }
  return novo;
}
