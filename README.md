# personal/parches

Rama personal (nunca se mergea a main, no contiene el código de aegis): solo parches y
configuración propia, para poder reproducir en cualquier PC el aegis de Enrique.
**Este fork es público: aquí no va ningún secreto, token ni credencial.**

```
patches/NNNN-tema.patch   git format-patch, en orden de aplicación
patches/NNNN-tema.meta    pr=… / base=… / tipo=pendiente-PR|personal
config/                   configuración saneada (ejemplos, instalador del wheel 'empresa')
apply.sh                  idempotente: ./apply.sh [--dir CHECKOUT] [--check] [--prune]
```

Numeración (para que los dos servidores no se pisen):

| rango | origen | tipo |
|---|---|---|
| 0001-0099 | enrique-latitude5480 | pendiente-PR |
| 0100-0199 | enrique-latitude5480 | personal |
| 0200-0299 | lesli-Latitude-5400 | pendiente-PR |
| 0300-0399 | lesli-Latitude-5400 | personal |

Uso: `git clone https://github.com/syalia-srl/aegis && cd aegis && /ruta/a/apply.sh`
(necesita user.name/user.email de git). Un parche se borra de aquí cuando su PR se mergea
(`./apply.sh --prune` lo avisa). Nunca `push --force` sobre esta rama: se hace `git pull --rebase` y push normal.

Estado: 0001 = PR syalia-srl/aegis#1289 (driver ACP + Devin) · 0101-0105 = cuota de Devin por /usage
e instalador local (personal). Probado sobre upstream b11904f4 y sobre upstream/main de 2026-12-23.
