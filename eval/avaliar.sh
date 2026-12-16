#!/bin/bash
# Avaliação de recuperação do AI-RAGJus: mede se a busca vetorial devolve o
# documento esperado para cada pergunta do gabarito em eval/perguntas.json.
#
# Uso:
#   bash eval/avaliar.sh              # offline, vetores fixture, sem Ollama
#   bash eval/avaliar.sh --ollama     # embeddings reais do modelo configurado
#   bash eval/avaliar.sh --top 3 --minimo-hit1 0.75
#
# O modo offline é determinístico e serve para CI: ele exercita o banco
# SQLite, a similaridade de cosseno e o ranking de buscar_trechos_relevantes
# com vetores conhecidos, sem rede. Ele não mede a qualidade do modelo de
# embedding. Para isso existe o modo --ollama, que gera os embeddings dos
# documentos e das perguntas com o modelo do config.conf, num banco
# temporário, sem tocar no acervo nem no cache reais.
#
# Saída: uma linha por pergunta e o resumo hit@1, hit@<top> e MRR.
# Código de saída 0 se hit@1 atingir o mínimo, 1 se ficar abaixo ou se a
# avaliação não puder rodar, 2 para opção desconhecida ou valor inválido.
set -u

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$APP_DIR" || exit 1

modo="offline"
top=3
minimo_hit1="0.75"

uso() {
    echo "Uso: bash eval/avaliar.sh [--offline|--ollama] [--top N] [--minimo-hit1 F]"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --offline) modo="offline" ;;
        --ollama) modo="ollama" ;;
        --top)
            shift
            top="${1:-}"
            if ! [[ "$top" =~ ^[0-9]+$ ]] || [ "$top" -eq 0 ]; then
                echo "Erro: --top espera um inteiro maior que zero." >&2
                uso >&2
                exit 2
            fi
            ;;
        --minimo-hit1)
            shift
            minimo_hit1="${1:-}"
            if ! [[ "$minimo_hit1" =~ ^[0-9]+([.][0-9]+)?$ ]] \
                || ! awk -v v="$minimo_hit1" 'BEGIN { exit !(v >= 0 && v <= 1) }'; then
                echo "Erro: --minimo-hit1 espera um número entre 0 e 1." >&2
                uso >&2
                exit 2
            fi
            ;;
        -h|--help)
            uso
            exit 0
            ;;
        *)
            echo "Erro: opção desconhecida: $1" >&2
            uso >&2
            exit 2
            ;;
    esac
    shift
done

for ferramenta in jq sqlite3; do
    if ! command -v "$ferramenta" >/dev/null 2>&1; then
        echo "Erro: $ferramenta não encontrado. Ele é pré-requisito do AI-RAGJus." >&2
        exit 1
    fi
done

# O gabarito precisa ser coerente antes de qualquer medição: todo documento
# esperado existe e, no modo offline, todos os vetores fixture têm a mesma
# dimensão, senão o ranking compararia vetores incompatíveis em silêncio.
if ! jq -e '
    type == "array" and length > 0
    and all(.[]; (.caminho | type == "string" and length > 0)
        and (.texto | type == "string" and length > 0)
        and (.vetor_fixture | type == "array" and length > 0
            and all(.[]; type == "number")))
' eval/documentos.json >/dev/null; then
    echo "Erro: eval/documentos.json inválido." >&2
    exit 1
fi

if ! jq -e --slurpfile docs eval/documentos.json '
    type == "array" and length > 0
    and all(.[]; (.pergunta | type == "string" and length > 0)
        and (.documento_esperado as $esperado
            | any($docs[0][]; .caminho == $esperado))
        and (.vetor_fixture | type == "array" and length > 0
            and all(.[]; type == "number")))
' eval/perguntas.json >/dev/null; then
    echo "Erro: eval/perguntas.json inválido ou com documento esperado inexistente." >&2
    exit 1
fi

if [ "$modo" = "offline" ]; then
    dimensoes=$(jq -s '[.[0][].vetor_fixture | length] + [.[1][].vetor_fixture | length] | unique | length' \
        eval/documentos.json eval/perguntas.json)
    if [ "$dimensoes" != "1" ]; then
        echo "Erro: vetores fixture com dimensões diferentes em eval/." >&2
        exit 1
    fi
fi

# shellcheck disable=SC1091
source "$APP_DIR/src/config.sh"
carregar_configuracoes "$APP_DIR"

# Banco temporário: a avaliação nunca lê nem escreve no cache real.
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
CACHE_DIR="$tmp_dir"
export CACHE_DIR

# Cores usadas por src/vector.sh no aviso do filtro de acervo.
YELLOW=""
NC=""
# shellcheck disable=SC1091
source "$APP_DIR/src/vector.sh"

if [ "$modo" = "ollama" ]; then
    # shellcheck disable=SC1091
    source "$APP_DIR/src/ai.sh"
    # Preflight sem prompt interativo: gerar_embedding pergunta no terminal
    # se o modelo estiver ausente, e uma avaliação não pode travar esperando
    # resposta. Se o Ollama não responder, falha com a causa, sem medir nada.
    if ! curl -fsS --max-time 5 "$OLLAMA_URL/api/tags" >/dev/null 2>&1; then
        echo "Erro: Ollama não respondeu em $OLLAMA_URL. Suba o Ollama ou rode sem --ollama." >&2
        exit 1
    fi
fi

inicializar_banco_vetorial

# Indexa um chunk por documento de avaliação.
while IFS= read -r documento; do
    caminho=$(printf '%s' "$documento" | jq -r '.caminho')
    texto=$(printf '%s' "$documento" | jq -r '.texto')
    if [ "$modo" = "ollama" ]; then
        vetor=$(gerar_embedding "$texto") || {
            echo "Erro: falha ao gerar embedding de $caminho." >&2
            exit 1
        }
    else
        vetor=$(printf '%s' "$documento" | jq -c '.vetor_fixture')
    fi
    salvar_bloco_vetorial "$caminho" "eval" 0 "$texto" "$vetor"
done <<EOF
$(jq -c '.[]' eval/documentos.json)
EOF

total=0
hit1=0
hit_top=0
soma_rr="0"

while IFS= read -r item; do
    pergunta=$(printf '%s' "$item" | jq -r '.pergunta')
    esperado=$(printf '%s' "$item" | jq -r '.documento_esperado')
    if [ "$modo" = "ollama" ]; then
        vetor_pergunta=$(gerar_embedding "$pergunta") || {
            echo "Erro: falha ao gerar embedding da pergunta: $pergunta" >&2
            exit 1
        }
    else
        vetor_pergunta=$(printf '%s' "$item" | jq -c '.vetor_fixture')
    fi

    # Pergunta vazia de propósito: o filtro de acervo por número de processo
    # não entra na avaliação, o que se mede aqui é o ranking vetorial.
    resultados=$(buscar_trechos_relevantes "$vetor_pergunta" "")
    posicao=$(printf '%s' "$resultados" | jq -r --arg esperado "$esperado" \
        'map(.caminho) | index($esperado) // -1 | . + 1')
    score=$(printf '%s' "$resultados" | jq -r --arg esperado "$esperado" \
        'map(select(.caminho == $esperado)) | .[0].score // 0')

    total=$((total + 1))
    if [ "$posicao" -eq 1 ]; then
        hit1=$((hit1 + 1))
    fi
    if [ "$posicao" -ge 1 ] && [ "$posicao" -le "$top" ]; then
        hit_top=$((hit_top + 1))
    fi
    if [ "$posicao" -ge 1 ]; then
        soma_rr=$(awk -v soma="$soma_rr" -v pos="$posicao" 'BEGIN { printf "%.6f", soma + 1 / pos }')
        if [ "$posicao" -eq 1 ]; then
            rotulo="ok"
        elif [ "$posicao" -le "$top" ]; then
            rotulo="parcial"
        else
            rotulo="falha"
        fi
        printf '[%s] posição %s (score %.3f) %s -> %s\n' "$rotulo" "$posicao" "$score" "$pergunta" "$esperado"
    else
        printf '[falha] fora dos resultados %s -> %s\n' "$pergunta" "$esperado"
    fi
done <<EOF
$(jq -c '.[]' eval/perguntas.json)
EOF

resumo=$(awk -v hit1="$hit1" -v hit_top="$hit_top" -v total="$total" \
    -v soma_rr="$soma_rr" -v top="$top" -v minimo="$minimo_hit1" '
    BEGIN {
        taxa_hit1 = (total > 0) ? hit1 / total : 0
        taxa_hit_top = (total > 0) ? hit_top / total : 0
        mrr = (total > 0) ? soma_rr / total : 0
        printf "hit@1 %.3f (%d/%d)  hit@%d %.3f (%d/%d)  MRR %.3f  mínimo hit@1 %.3f",
            taxa_hit1, hit1, total, top, taxa_hit_top,
            hit_top, total, mrr, minimo
        exit !(taxa_hit1 >= minimo)
    }')
status_resumo=$?

echo "Modo: $modo"
echo "$resumo"

if [ "$status_resumo" -ne 0 ]; then
    echo "Avaliação abaixo do mínimo de hit@1." >&2
    exit 1
fi
exit 0
