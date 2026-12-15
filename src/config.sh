#!/bin/bash
# =========================================================================
# AI-JusRAG - Módulo de Gerenciamento de Configuração
# =========================================================================

# Carrega as configurações do arquivo config.conf ou define padrões caso não exista
carregar_configuracoes() {
    local app_dir="$1"
    local config_file="$app_dir/config.conf"
    
    # Valores padrão iniciais (caso o arquivo não exista)
    PASTA_ALVO="./docs"
    CACHE_DIR="./.cache_vetorial"
    OLLAMA_URL="http://localhost:11434"
    MODELO_IA="qwen2.5:7b"
    MODELO_EMBEDDING="nomic-embed-text"
    MAX_FILE_SIZE_MB=50
    CHUNK_SIZE=1000
    CHUNK_OVERLAP=200
    TEMPERATURA=0

    if [ -f "$config_file" ]; then
        # Lê linha a linha para carregar apenas variáveis bem formatadas e evitar execução de código arbitrário
        while IFS='=' read -r key value || [ -n "$key" ]; do
            # Ignora linhas vazias ou comentários
            [[ "$key" =~ ^[[:space:]]*# ]] && continue
            [[ -z "${key//[[:space:]]/}" ]] && continue
            
            # Limpa espaços em branco e aspas das variáveis
            key=$(echo "$key" | xargs)
            value=$(echo "$value" | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//" | xargs)
            
            case "$key" in
                PASTA_ALVO) PASTA_ALVO="$value" ;;
                CACHE_DIR) CACHE_DIR="$value" ;;
                OLLAMA_URL) OLLAMA_URL="$value" ;;
                MODELO_IA) MODELO_IA="$value" ;;
                MODELO_EMBEDDING) MODELO_EMBEDDING="$value" ;;
                MAX_FILE_SIZE_MB) MAX_FILE_SIZE_MB="$value" ;;
                CHUNK_SIZE) CHUNK_SIZE="$value" ;;
                CHUNK_OVERLAP) CHUNK_OVERLAP="$value" ;;
                TEMPERATURA) TEMPERATURA="$value" ;;
            esac
        done < "$config_file"
    fi
    
    # Exporta para os outros scripts
    export PASTA_ALVO CACHE_DIR OLLAMA_URL MODELO_IA MODELO_EMBEDDING MAX_FILE_SIZE_MB CHUNK_SIZE CHUNK_OVERLAP TEMPERATURA
}

# Valida as configurações carregadas. Com o segundo argumento igual a 1,
# exige Ollama em localhost, que é o regime air-gapped do produto.
# Sem esse argumento, uma URL fora de localhost vira aviso, não erro,
# para não quebrar quem roda o Ollama em outra máquina da rede local.
validar_configuracoes() {
    local estrito_localhost="${1:-0}"
    local erros=0

    _erro_config() {
        echo "Erro de configuração: $1" >&2
        erros=$((erros + 1))
    }

    [ -n "${PASTA_ALVO:-}" ] || _erro_config "PASTA_ALVO está vazio"
    [ -n "${CACHE_DIR:-}" ] || _erro_config "CACHE_DIR está vazio"
    [ -n "${MODELO_IA:-}" ] || _erro_config "MODELO_IA está vazio"
    [ -n "${MODELO_EMBEDDING:-}" ] || _erro_config "MODELO_EMBEDDING está vazio"

    if ! [[ "${OLLAMA_URL:-}" =~ ^https?://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?(/.*)?$ ]]; then
        if [ "$estrito_localhost" = "1" ]; then
            _erro_config "OLLAMA_URL fora de localhost: ${OLLAMA_URL:-<vazio>}"
        else
            echo "Aviso: OLLAMA_URL fora de localhost (${OLLAMA_URL:-<vazio>}). Isso sai do regime air-gapped." >&2
        fi
    fi

    local chave valor
    for chave in MAX_FILE_SIZE_MB CHUNK_SIZE CHUNK_OVERLAP; do
        valor="${!chave:-}"
        if ! [[ "$valor" =~ ^[0-9]+$ ]]; then
            _erro_config "$chave deve ser um inteiro maior ou igual a zero, atual: ${valor:-<vazio>}"
        fi
    done

    if [[ "${MAX_FILE_SIZE_MB:-}" =~ ^[0-9]+$ ]] && [ "$MAX_FILE_SIZE_MB" -eq 0 ]; then
        _erro_config "MAX_FILE_SIZE_MB deve ser maior que zero"
    fi
    if [[ "${CHUNK_SIZE:-}" =~ ^[0-9]+$ ]] && [ "$CHUNK_SIZE" -eq 0 ]; then
        _erro_config "CHUNK_SIZE deve ser maior que zero"
    fi
    if [[ "${CHUNK_SIZE:-}" =~ ^[0-9]+$ ]] && [[ "${CHUNK_OVERLAP:-}" =~ ^[0-9]+$ ]] \
        && [ "$CHUNK_OVERLAP" -ge "$CHUNK_SIZE" ]; then
        _erro_config "CHUNK_OVERLAP ($CHUNK_OVERLAP) deve ser menor que CHUNK_SIZE ($CHUNK_SIZE)"
    fi

    if ! [[ "${TEMPERATURA:-}" =~ ^[0-9]+([.][0-9]+)?$ ]] \
        || ! awk -v t="${TEMPERATURA:-}" 'BEGIN { exit !(t >= 0 && t <= 1) }'; then
        _erro_config "TEMPERATURA deve estar entre 0 e 1, atual: ${TEMPERATURA:-<vazio>}"
    fi

    unset -f _erro_config
    [ "$erros" -eq 0 ]
}

# Atualiza uma chave de configuração no config.conf
atualizar_configuracao() {
    local chave="$1"
    local valor="$2"
    local app_dir="$3"
    local config_file="$app_dir/config.conf"

    if [ ! -f "$config_file" ]; then
        echo "# AI-JusRAG Configuration File" > "$config_file"
    fi

    # Atualiza a variável na memória atual para uso imediato do script
    case "$chave" in
        PASTA_ALVO) PASTA_ALVO="$valor" ;;
        CACHE_DIR) CACHE_DIR="$valor" ;;
        OLLAMA_URL) OLLAMA_URL="$valor" ;;
        MODELO_IA) MODELO_IA="$valor" ;;
        MODELO_EMBEDDING) MODELO_EMBEDDING="$valor" ;;
        MAX_FILE_SIZE_MB) MAX_FILE_SIZE_MB="$valor" ;;
        CHUNK_SIZE) CHUNK_SIZE="$valor" ;;
        CHUNK_OVERLAP) CHUNK_OVERLAP="$valor" ;;
        TEMPERATURA) TEMPERATURA="$valor" ;;
    esac

    # Atualiza ou adiciona a linha no arquivo
    if grep -q "^$chave=" "$config_file"; then
        # Modifica em plataformas Linux e macOS de forma compatível
        if [ "$(uname -s)" = "Darwin" ]; then
            sed -i '' "s|^$chave=.*|$chave=\"$valor\"|" "$config_file"
        else
            sed -i "s|^$chave=.*|$chave=\"$valor\"|" "$config_file"
        fi
    else
        echo "$chave=\"$valor\"" >> "$config_file"
    fi
}
