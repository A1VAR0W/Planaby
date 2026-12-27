# Tu asistente en tu propio Debian

El secretario puede preguntar a **Codex, con tu cuenta de ChatGPT**, que corre en tu servidor. Es solo para ti: el puente
lo instalas tú, usa tu sesión y Planaby lo ve como «otro servicio». Quien no tenga tu clave ni esté en tu Tailscale no
llega a él, y la app de los demás no cambia.

```
iPhone (Planaby) ──https, solo Tailscale, con clave──▶ Debian (distribution/ia.py) ──▶ codex exec ──▶ ChatGPT
```

- **Qué recibe:** lo que preguntas, los nombres de tus espacios y los días de la agenda y las tareas pendientes que
  necesite para contestar. Con «Darle mi agenda de entrada» recibe siempre las dos próximas semanas, las tareas, tu
  horario, tus horas de más concentración y tu método de enfoque. No recibe notas, música ni sesiones de Enfoque.
- **Qué hace:** contesta, busca en internet y pide cambios. Planaby los comprueba y los hace, o espera tu toque.
- **Memoria:** la conversación la lleva Planaby y se borra cada día o al cerrar la app. Codex va con `--ephemeral`: el
  servidor no guarda nada y no sale en tu historial de ChatGPT. Lo que OpenAI guarde o use para entrenar depende de tu
  cuenta (ChatGPT › Ajustes › Controles de datos).
- **Cuánto tarda** (medido en el PC, 27 de diciembre): 5-7 s para contestar o pedir un cambio, unos 15-25 s si busca, y
  algo más si busca y luego apunta.
- **Si no responde** (Debian apagado o Tailscale sin conectar), se nota en 6 s y contesta la IA de Apple.

## Instalarlo

Hace falta Codex instalado en el servidor con tu usuario (con el instalador de OpenAI), y Tailscale en el servidor y en el iPhone.

1. Desde el PC, en la carpeta del proyecto: `scp distribution/ia.py distribution/planaby-ia.service distribution/instalar-ia.sh SERVIDOR:`
2. En el servidor: `sudo bash instalar-ia.sh`. La primera vez enseña un enlace y un código: entra con tu cuenta de ChatGPT.
   Si no te deja, activa el acceso con código en ChatGPT › Ajustes › Seguridad.
3. En el servidor: `sudo tailscale serve --bg --https=9446 http://127.0.0.1:4517`. Usa `serve`, nunca `funnel`: con
   `funnel` quedaría a la vista de todo internet.
4. `sudo cat /etc/planaby-ia/clave` enseña la clave.
5. En Planaby: Ajustes › Tu asistente › Añadir otro servicio.
   - Nombre: el que quieras. Dirección: `https://TU-SERVIDOR.ts.net:9446/v1`. Pega la clave y pulsa «Comprobar».
   - Enciende «Busca él mismo en internet» y «Darle mi agenda de entrada», y guarda.

Para actualizar el puente o Codex, repite 1 y 2: conserva la clave y la sesión. Para quitarlo:
`sudo tailscale serve --https=9446 off` y `sudo systemctl disable --now planaby-ia`.

Si contesta bien pero al buscar sale «He cortado la respuesta», tu Codex llama a la búsqueda de otra forma: actualízalo y
repite 1 y 2. Está medido con la versión 0.180.

## Seguridad

- Codex trae de serie terminal, archivos y los conectores de tu cuenta de ChatGPT (en la prueba, 308 herramientas). El
  puente lo apaga todo menos la búsqueda y, si aun así aparece otra cosa, corta la respuesta.
- Corre con un usuario propio (`planaby-ia`), sin `sudo` ni Docker, sin ver `/home`, y con su propia sesión de Codex.
- **Quien pide cambios no lee páginas de internet.** Para buscar, la IA de la agenda solo pasa la pregunta a otra conversación, que
  ni ve tu agenda ni puede cambiar nada. Desde que lee algo de internet, y hasta el día siguiente o hasta que cierres la
  app, todo cambio que pida la IA espera tu toque, y solo se busca lo que tú escribas, tal cual.
- El registro del servidor solo apunta la hora, la ruta, si ha ido bien y el motivo si falla. Nunca lo que preguntas.

## Por qué Codex y no Claude

Codex ya estaba en el servidor y OpenAI documenta usarlo así con la cuenta de ChatGPT en un equipo propio, aunque
recomienda clave de API para automatizar. Anthropic pide clave de API para lo que no sea uso personal normal de Claude
Code. Cambiar de uno a otro es cambiar `run` y `read` en `ia.py`: la app no se toca. Gasta del límite de tu plan.

## Pruebas

`cd distribution && python -m unittest test_ia` (sin Codex ni red).
