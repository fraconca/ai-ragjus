#!/bin/bash
# Checagens locais do AI-RAGJus, sem rede e sem Ollama rodando.
# Uso: bash tests/check.sh
# Com REQUIRE_SHELLCHECK=1, a ausência do ShellCheck vira erro em vez de aviso.
set -u

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$APP_DIR" || exit 1

falhas=0
ok() { echo "[ok] $1"; }
falha() {
    echo "[falha] $1" >&2
    falhas=$((falhas + 1))
}

scripts=(jus.sh setup.sh src/ai.sh src/config.sh src/ingest.sh src/ui.sh src/vector.sh modules/models.sh tests/check.sh eval/avaliar.sh)

for script in "${scripts[@]}"; do
    if bash -n "$script"; then
        ok "sintaxe: $script"
    else
        falha "sintaxe: $script"
    fi
done

if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -x "${scripts[@]}"; then
        ok "shellcheck"
    else
        falha "shellcheck"
    fi
elif [ "${REQUIRE_SHELLCHECK:-0}" = "1" ]; then
    falha "shellcheck não encontrado e REQUIRE_SHELLCHECK=1"
else
    echo "[aviso] shellcheck não encontrado, etapa pulada. Instale para a checagem completa."
fi

# Smoke test do modo não interativo: ajuda sai com código 0 e mostra o uso.
if ajuda="$(bash jus.sh --help)" && printf '%s' "$ajuda" | grep -q -- "--check"; then
    ok "jus.sh --help"
else
    falha "jus.sh --help"
fi

# Opção desconhecida deve falhar com código 2, sem abrir o menu.
bash jus.sh --opcao-que-nao-existe >/dev/null 2>&1
if [ "$?" -eq 2 ]; then
    ok "jus.sh rejeita opção desconhecida"
else
    falha "jus.sh deveria rejeitar opção desconhecida com código 2"
fi

# Valida o config.conf.example num diretório temporário, sem tocar no
# config.conf real e sem executar o arquivo de configuração.
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
cp config.conf.example "$tmp_dir/config.conf"
if (
    # shellcheck disable=SC1091
    source "$APP_DIR/src/config.sh"
    carregar_configuracoes "$tmp_dir"
    validar_configuracoes 1
); then
    ok "config.conf.example válido e em localhost"
else
    falha "config.conf.example inválido"
fi

# Uma configuração quebrada precisa ser rejeitada: overlap maior que o chunk
# e Ollama fora de localhost no modo estrito.
sed -e 's/^CHUNK_OVERLAP=.*/CHUNK_OVERLAP=2000/' \
    -e 's|^OLLAMA_URL=.*|OLLAMA_URL="https://exemplo.com"|' \
    config.conf.example > "$tmp_dir/config.conf"
if (
    # shellcheck disable=SC1091
    source "$APP_DIR/src/config.sh"
    carregar_configuracoes "$tmp_dir"
    validar_configuracoes 1
) >/dev/null 2>&1; then
    falha "configuração quebrada deveria ser rejeitada"
else
    ok "configuração quebrada é rejeitada"
fi

# Avaliação de recuperação offline: vetores fixture determinísticos medem
# hit@1, hit@3 e MRR do ranking vetorial sem rede e sem Ollama. Se uma
# mudança na busca quebrar o ranking, esta checagem falha.
if bash eval/avaliar.sh >/dev/null 2>&1; then
    ok "avaliação de recuperação offline (eval/avaliar.sh)"
else
    falha "avaliação de recuperação offline abaixo do mínimo de hit@1"
fi

if [ "$falhas" -eq 0 ]; then
    echo "Todas as checagens passaram."
    exit 0
fi
echo "$falhas checagem(ns) falharam." >&2
exit 1
