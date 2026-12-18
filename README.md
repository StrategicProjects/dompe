# dompe

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.25396729.svg)](https://doi.org/10.5281/zenodo.25396729) [![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE) [![Lifecycle: experimental](https://img.shields.io/badge/lifecycle-experimental-orange.svg)](https://lifecycle.r-lib.org/articles/stages.html#experimental)

Clientes finos, **não oficiais**, dos diários oficiais municipais de Pernambuco, em Python
e em R: o diário da AMUPE (`diariomunicipal.com.br/amupe`, 176 municípios e 16 consórcios)
e os diários próprios do Recife, de Jaboatão dos Guararapes, de Camaragibe, de Caruaru, de
Petrolina e de Santa Cruz do Capibaribe.

> **Aviso.** Os textos são de cada município e da
> [AMUPE](https://www.diariomunicipal.com.br/amupe/). Estes pacotes apenas leem as páginas
> públicas; não são oficiais, não têm vínculo com as prefeituras nem com a AMUPE, e a
> publicação original é a fonte válida.

Os sites são serviços internos, sem contrato: podem mudar ou fechar sem aviso.

Os nomes das funções são em inglês, e cada uma tem um apelido em português; as colunas e
os campos dos dados ficam em português.

## Python

```python
import dompe

c = dompe.Client()
acts = c.items("olinda", "2026-12-01", "2026-12-18")      # matérias da AMUPE (sem o texto)
c.item(acts[0].codigo).texto                              # texto de uma matéria
c.search('"dispensa de licitação"', entity="igarassu")    # busca por palavra do próprio site
eds = c.editions("recife", "2026-12-01")                  # edições de um diário próprio
c.edition_text(eds[0])                                    # texto, por ato ou por página do PDF

c = dompe.Cliente()                                       # os mesmos, em português
c.materias("olinda", "2026-12-01"); c.materia("28B0EDEC"); c.buscar("merenda")
c.edicoes("jaboatao", "2026-12-01"); c.texto_da_edicao(eds[0])
```

Só biblioteca padrão. O texto de edição em PDF exige o `pdftotext` (poppler) na máquina.

## R

```r
library(dompe)

acts <- dom_items("olinda", "2026-12-01", "2026-12-18")
dom_item(acts$codigo[1])$texto
dom_search('"dispensa de licitação"', entity = "igarassu")
eds <- dom_editions("recife", "2026-12-01")
dom_edition_text(eds[1, ])

dom_materias("olinda", "2026-12-01"); dom_materia("28B0EDEC"); dom_buscar("merenda")
dom_edicoes("jaboatao", "2026-12-01"); dom_texto_edicao(eds[1, ])
```

O texto de edição em PDF exige o pacote `pdftools`.

## Fontes

| Fonte | Quem | O que entrega | Desde |
|---|---|---|---|
| `amupe` | 176 municípios e 16 consórcios (`catalog()` / `dom_entities()`) | lista de matérias por entidade e período; texto de cada matéria; busca por palavra | 2009 (cada entidade entrou numa data) |
| `recife` | Recife | edições; texto por ato nas antigas, PDF nas recentes | 2001 |
| `jaboatao` | Jaboatão dos Guararapes | edições em HTML, um trecho por publicação | ago/2015 |
| `camaragibe` | Camaragibe (que também segue na AMUPE) | PDF do dia | 17/12/2020 |
| `caruaru` | Caruaru | PDF por edição; o acervo inteiro vem numa requisição | 07/12/2011 |
| `petrolina` | Petrolina | PDF por edição; uma requisição por mês e mais uma para achar o PDF | 03/2014 |
| `santa-cruz-do-capibaribe` | Santa Cruz do Capibaribe (que também está na AMUPE) | atos em HTML, um por "edição", com o texto e o anexo; período antigo custa até umas 20 requisições para ser achado | ~2019 |

Fora do catálogo, por não estarem na AMUPE nem terem cliente aqui: Serra Talhada, Santa
Cruz, Bom Conselho e Cabrobó.

## Comportamento comum

- **Ritmo:** uma requisição a cada 1,5 s por site e a cada 3 s na AMUPE (nunca menos).
- **429 (pedido de espera):** o cliente espera e continua; se o site insistir, é erro
  (`RateLimited` / `dompe_rate_limited`). Em 2026-12-18 a AMUPE respondeu 429 depois de
  cerca de 280 consultas em 7 minutos; o tamanho da janela não foi medido.
- **403 (bloqueio):** erro próprio (`Blocked` / `dompe_blocked`), nunca repetido nem
  contornado. O agente de usuário identifica o pacote.
- **Formato inesperado:** se a página não tiver a estrutura esperada, o erro diz isso em
  vez de devolver dado errado.
- **Teto da pesquisa da AMUPE:** o site mostra no máximo 2.000 matérias por consulta;
  `items()` / `dom_items()` repartem o período sozinhos.

## Limites conhecidos

- Na AMUPE, o texto custa uma requisição por matéria. Para muito volume, planeje em lotes.
- PDF: o texto vem na ordem em que a ferramenta lê as colunas; serve para achar a página.
- Os textos trazem nomes e documentos de pessoas. São atos públicos, mas quem montar base
  consultável por pessoa responde pela finalidade (LGPD).

## Organização

```
spec/api.json            contrato: endereços, ritmos e limites de cada fonte
spec/entidades_amupe.tsv catálogo de entidades da AMUPE (do formulário do site)
spec/fixtures/           amostras reais usadas nos testes dos dois pacotes
python/                  pacote Python
r/                       pacote R
scripts/sync_spec.sh     copia contrato, catálogo e amostras para dentro dos pacotes
```

Mudou algo em `spec/`: rode `scripts/sync_spec.sh` (um teste de cada pacote falha se a
cópia estiver defasada).
