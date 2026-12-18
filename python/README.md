# dompe (Python)

Unofficial, thin client for the **municipal official gazettes of Pernambuco, Brazil**: the
gazette of AMUPE (`diariomunicipal.com.br/amupe`, 176 municipalities and 16 consortia) and
the own gazettes of Recife, Jaboatão dos Guararapes, Camaragibe, Caruaru, Petrolina and
Santa Cruz do Capibaribe.

> **Notice.** The texts belong to each municipality and to
> [AMUPE](https://www.diariomunicipal.com.br/amupe/). This package only reads the public
> pages; it is not official, has no tie to the municipalities or to AMUPE, and the original
> publication is the valid source.

```python
import dompe

c = dompe.Client()
acts = c.items("olinda", "2026-12-01", "2026-12-18")      # list of Item (metadata)
act = c.item(acts[0].codigo)                              # ItemText, with .texto
c.search('"dispensa de licitação"', entity="igarassu")    # the site's own word search

eds = c.editions("recife", "2026-12-01")                  # list of Edition
parts = c.edition_text(eds[0])                            # list of Part (act or PDF page)

# the same, by the Portuguese aliases
c = dompe.Cliente()
materias = c.materias("olinda", "2026-12-01", "2026-12-18")
c.materia(materias[0].codigo).texto
```

Standard library only. Text of PDF editions needs `pdftotext` (poppler) on the machine.

The sites are internal services with no contract: they may change or close without notice.
Requests are paced (3 s on AMUPE, 1.5 s elsewhere); on a 429 the client waits and goes on,
and a 403 is an error that is never retried or worked around.
