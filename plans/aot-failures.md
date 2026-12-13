# `--aot`: ruido en consola y 47 fallos `rx '**' range error`

## Context

`bin/backpack ensure --aot` (commit `3bed098`) termina con `exit 1` en este
equipo: 47 de 750 archivos no producen unidad nativa, y la consola escupe ~500
líneas de `Warning (emacs): Org version mismatch` más 47 líneas
`"…": Error rx '**' range error`. Ninguna de las dos cosas es un problema de
Org ni de Emacs: son dos bugs nuestros.

## Investigación

### 1. El ruido no viene del compilador, viene de nuestro volcado del log

- `bin/backpack ensure --aot` **sin** `--verbose` escribe 0 líneas en stdout y
  506 + 47 líneas en **stderr** (`/tmp/A.err`). Con el driver invocado
  directamente (`backpack-native-compile-aot`) no aparece nada: la diferencia
  es `ensure.el`.
- El aviso se inyecta con `(advice-add 'native-compile-async :before …)` y el
  valor en el padre es `PARENT-FLAG=nil VERBOSE=nil JOBS=12 NFILES=47`: la
  bandera de Emacs está en nil, así que el escáner de `comp-run` no interviene.
- El texto que aparece es el **contenido del buffer del compilador**
  (`Compiling <file>...`, los `warn` de Org, los `Error rx`), que en Emacs se
  mezcla en `*Native-compile-Log*` porque `make-process` va con `:buffer` y sin
  `:stderr` (verificado: el stdout/stderr del hijo aterriza en el buffer).
- Quien lo imprime en consola es `backpack--native-comp-flush-log`
  (`lisp/backpack-native-comp.el`), que se llama **siempre** después de
  esperar a los workers y **no tiene la guarda de verboso** (la docstring dice
  "so `--verbose` copies it over", pero el código sólo comprueba que el buffer
  exista). Por eso el log de `ensure` también lo recoge (19 líneas: el
  `*Messages*` final), y por eso mi probe no lo mostraba (ahí no se llamaba).

**Bug**: falta la guarda `(when backpack-native-compile-verbose …)`.

### 2. Los 47 fallos son unidades nativas envenenadas por nuestra propia pasada anterior

Cadena de evidencia:

1. `org-element.elc` (bytecode) **carga bien**; su unidad
   `.cache/eln/31.1-705e8017/org-element-95643af5-b34631d6.eln` (fecha
   **03:01**, de la primera pasada AOT, *antes* del arreglo de `load-path`)
   **falla** con `rx '**' range error`. Recompilada hoy con el `load-path`
   corregido, la unidad nueva carga sin avisos.
2. En el worker, el `rx-to-string` que revienta recibe
   `(seq line-start (** 1 nil "*") " ")` **sin** argumento de modo:
   es exactamente la forma que genera el `org-headline-re` de **Org 9.8.7**
   (el que viene en Emacs 31.1), cuya versión nueva (elpaca, **10.0-pre**)
   tiene guarda para `nil` y pasa `t` como modo. En el worker `locate-library`
   y `symbol-file` apuntan a la versión de elpaca, y `load-file-name` al cargar
   el error es `org-element.elc`: el código viejo no está en el `.elc`, está
   **incrustado en el `.eln`**.
3. El error lo lanza **`rx`**, la librería de notación Rx de Emacs
   (`rx-to-string`), al recibir `(** 1 nil "*")`: una repetición acotada con
   máximo `nil`, que `rx--translate-bounded-repetition` rechaza porque exige
   `(natnump max-count)` (`lisp/emacs-lisp/rx.el:884`). No es una
   incompatibilidad entre Org y Emacs: es una forma Rx inválida que llega desde
   código viejo incrustado.
4. `org-headline-re` es un `defsubst`: la compilación nativa lo **inlinea con
   el `org-macs` cargado en ese momento**. En la pasada de las 03:01 los
   workers no tenían los `builds/` de elpaca en `load-path`, así que inlinearon
   el de Emacs (9.8.7) → `(** 1 nil …)` → `rx` range error al cargar la unidad.
   El mismo worker incrustó el literal de `org-assert-version` del builtin →
   los `Warning (emacs): Org version mismatch` (9.8.7 vs `org-release`
   10.0-pre) que salen cada vez que se carga esa unidad.
5. Los 47 archivos que fallan son exactamente los que **cargan `org`** para
   expandir macros (`citar-org`, `org-roam/*`, `anvil-org*`, `citeproc`,
   `pdf-tools`, `org/*`…): el worker muere al cargar la unidad envenenada de
   `org-element` antes de compilar nada, así que nunca generan su propia
   unidad y el problema se retroalimenta.

**Bug**: el pase AOT considera "fresca" cualquier unidad existente que sea más
nueva que su fuente. Pero una unidad nativa **incrusta el código de las
dependencias que se cargaron al compilarla**, y el nombre/mtime no dicen nada
sobre ese entorno. Un cambio en la resolución de dependencias (como el arreglo
de `load-path` del commit `3bed098`) deja unidades válidas por fecha e
inválidas por contenido.

## Approach

### Arreglo 1 — consola tersa (una línea)

`backpack--native-comp-flush-log`: mover el volcado dentro de
`(when backpack-native-compile-verbose …)`, como ya documenta su docstring.
`--aot` queda con el resumen; `--aot --verbose` sigue volcando el log (que es
lo que hace útil el `--verbose` para diagnosticar fallos).

### Arreglo 2 — invalidar unidades cuando cambia el entorno de compilación

Huella del entorno, guardada en `.cache/state/native-comp-env.eld`:

```elisp
(list emacs-version (backpack--eln-abi-dir) dirs)   ; dirs = los que añade el pase
```

- Al empezar el pase, si la huella no coincide con la guardada (o no existe),
  borrar **todas** las unidades del ABI actual con
  `backpack--clear-native-compile-cache` (include-current), y reescribir la
  huella antes de encolar. Así el primer `--aot` tras cualquier cambio de
  `load-path`/layout se autorrepara (y en esta máquina limpia de paso el
  veneno de las 03:01).
- La huella incluye `emacs-version` y el ABI (el directorio de unidades ya es
  por ABI, así que es redundante pero explícito) y los directorios que el pase
  mete en `load-path`, que es lo que determina qué se inlinea.
- No se escribe la huella sólo si el pase termina bien: se escribe antes de
  encolar, para que un fallo real no provoque un borrado completo en cada run.

Coste: un recompilado completo (≈750 archivos, ~3 min) la primera vez después
de cada cambio de entorno; el resto de pasadas siguen siendo incrementales.

### Documentación

- `AGENTS.md`, sección "Native compilation": una nota de que las unidades
  incrustan macroexpansiones de dependencias, y que por eso el pase estampa su
  entorno y borra el ABI actual cuando cambia.
- `README.md`: nada (el comportamiento visible no cambia salvo que la consola
  deja de escupir el log).

## Files to modify

| File | Change |
|---|---|
| `lisp/backpack-native-comp.el` | guarda de verboso en `backpack--native-comp-flush-log`; huella de entorno (`backpack--native-comp-env-file`, cálculo, comparación, borrado y escritura) e invocación al inicio de `backpack-native-compile-aot` |
| `test/native-comp/backpack-native-comp.el` | tests: el flush sólo habla en verboso; huella estable/igual → no borra; huella distinta o ausente → borra el ABI actual y escribe la nueva |
| `AGENTS.md` | nota sobre unidades nativas y huella de entorno |

## Reuse

- `backpack--clear-native-compile-cache` (con `include-current`) —
  `lisp/backpack-native-comp.el`.
- Patrón de fichero de estado: `backpack--build-version-file` /
  `backpack--build-version-write` (`lisp/backpack-sync.el`) — mismo estilo de
  `.eld` con cabecera `;; -*- lisp-data -*-`.
- `backpack-cache-dir` / `backpack-state-dir` (ya definidos en `backpack.el`
  antes de requerir el módulo).
- Tests existentes de AOT (`backpack-native-comp-aot-*`) para el estilo de
  fixtures con `backpack--native-comp-package-dirs` y stubs.

## Steps

- [x] `backpack--native-comp-flush-log`: volcar sólo con
      `backpack-native-comp-verbose`.
- [x] `backpack--native-comp-env-file` + `backpack--native-comp-env-read` /
      `-write` / `-fingerprint`, siguiendo el patrón de `build-version.eld`.
- [x] En `backpack-native-compile-aot`: calcular la huella con los
      `directories` y los directorios de los candidatos, comparar, borrar si
      difiere y escribir la nueva antes de encolar.
- [x] Tests nuevos (flush silencioso salvo verboso; huella igual no borra;
      huella distinta borra y escribe).
- [x] `AGENTS.md`: nota en "Native compilation".
- [ ] Verificación manual y medición (ver abajo).

## Verification

1. `emacs --batch -l test/all-tests.el -f ert-run-tests-batch-and-exit` en
   verde (hoy 195 tests).
2. `bin/backpack ensure --aot` en esta máquina:
   - primera pasada: borra las unidades del ABI (limpia el veneno), recompila
     ~750 archivos, **0 fallidos**, `exit 0`;
   - consola: sólo el resumen (`natively compiled N file(s) …`), sin líneas de
     Org ni `rx`;
   - log en `.cache/etc/ensure-*.log` con el detalle del compilador.
3. Segunda pasada: `0 file(s) to natively compile`, rápida, `exit 0`.
4. `bin/backpack ensure --aot --verbose`: sí muestra el log del compilador.
5. Comprobar que la unidad nueva de `org-element` carga bien
   (`(require 'org-element)` con `native-comp-eln-load-path` apuntando al
   caché) y que `org-release` coincide (sin `Org version mismatch`).
6. Regresión: `touch` un `.elc` de un paquete con módulo y confirmar que el
   pase sigue recompilando sólo ese archivo (la huella no cambia).

## Decisiones (revisión)

1. **Huella de entorno**: aprobada. El pase estampa `emacs-version`, el ABI
   (`backpack--eln-abi-dir`) y los directorios que añade a `load-path`; si la
   huella guardada no coincide, borra las unidades del ABI actual
   (`backpack--clear-native-compile-cache` con `include-current`) y reescribe
   la huella antes de encolar. Coste: un recompilado completo la primera vez
   tras cada cambio de entorno, incremental el resto.
2. **Código de salida**: se mantiene `exit 1` cuando `--aot` no consigue una
   unidad para algún archivo (incluido el caso "no usable"). Tras estos
   arreglos no habrá fallos en esta máquina, así que no afecta al día a día.

## Medido (2026-12-13, Emacs 31.1, ABI 31.1-705e8017, 12 núcleos)

| Pasada | Resultado |
|---|---|
| `bin/backpack ensure --aot` tras el arreglo | detecta entorno nuevo, borra las unidades del ABI, **750 archivos compilados en 142 s, 0 fallidos**, `exit 0`, **0 líneas** de Org/`rx` en stdout y stderr |
| segunda pasada | `0 file(s) to natively compile`, 15 s, `exit 0` |
| `touch builds/consult/consult.elc` + `--aot` | exactamente **1** archivo (749 al día), unidad regenerada, huella sin cambio (no borra) |
| `--aot --verbose` | imprime `Backpack: compiling <file>` y el log del compilador |
| unidad nueva de `org-element` | carga bien, `org-release` 10.0-pre, sin `Org version mismatch` |

Tests: 199/199 (4 nuevos: flush silencioso, huella ordenada/estable,
invalidación por cambio, estampado en el pase AOT).
