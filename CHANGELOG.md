# Changelog

Todas as mudanças relevantes deste projeto serão documentadas aqui.
O formato segue [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/)
e o versionamento segue [Semantic Versioning](https://semver.org/lang/pt-BR/).

## [Não publicado]

### Adicionado

- Modos não interativos `./jus.sh --help` e `./jus.sh --check`, que mostram a
  ajuda e validam a configuração sem abrir o menu.
- Validação de configuração com mensagens claras: campos obrigatórios,
  limites numéricos, `CHUNK_OVERLAP` menor que `CHUNK_SIZE`, temperatura
  entre 0 e 1 e aviso quando o Ollama sai de `localhost`.
- `tests/check.sh` com sintaxe de todos os scripts shell, ShellCheck quando
  disponível, smoke test da CLI e validação do `config.conf.example`.

### Removido

- `config.conf` e `.cache_vetorial/rag_store.db` do versionamento. São estado
  local gerado pelo setup e pela indexação, recriados na máquina de cada
  usuário a partir do `config.conf.example` e dos documentos dele.
