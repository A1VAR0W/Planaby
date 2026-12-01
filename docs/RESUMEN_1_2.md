# Planaby 1.2: resumen de la versión final

Qué hay de nuevo, por qué es así, qué se ha corregido y qué falta probar en el iPhone. El detalle
técnico y las listas de pruebas están en [V1_2.md](V1_2.md).

## Lo nuevo y cómo está pensado

| Función | Qué hace | Por qué es así |
|---|---|---|
| **Aislarme** (ya publicada) | Enciende y apaga tu Concentración con dos atajos y enseña lo último que contó iOS | Nunca dice «activa» sin una señal real de iOS |
| **Notificaciones prioritarias** | Atajos se las pasa a Planaby y Enfoque enseña las dos primeras | Se guardan antes de llamar a la IA, para que un fallo de la IA no las pierda |
| **Secretaria** | Responde sobre tu agenda, tareas y mensajes; planifica, cambia y habla | Las preguntas se contestan con tus datos y sin IA. Para guardar hay que tocar un botón |
| **Sobre ti** | Pregunta por tu trabajo, estudios, ritmo, horario, pausas y citas | Una pregunta por pantalla, solo las que te tocan, y todas se pueden saltar |
| **El día por horas** | Cada cosa ocupa lo que dura; se arrastra y los huecos se tocan | Todo se puede hacer también sin arrastrar, y hay «Deshacer» |
| **Añadir en una frase** | «Dentista jueves 17:00 1 h», con lo que se guardará a la vista | Se entiende sin IA y la hora nunca se inventa |
| **Enfoque** | El mismo anillo antes y durante la sesión, y lo demás en «Más» | Una acción principal por pantalla y un solo panel a la vez |
| **Guías paso a paso** | Todo lo que se hace fuera de Planaby, en Ajustes | Una cosa por pantalla, con botones para copiar y abrir. Solo da por comprobado lo que tiene una señal real |

### Cómo se adapta la IA a ti

Siempre en este orden: **lo que dices ahora → tu perfil → lo que deduce la IA → preguntar**. El día y
la hora de inicio nunca salen del perfil. Si contestas algo nuevo, pregunta antes de recordarlo. Las
peticiones sencillas se entienden con reglas, aunque no haya IA. Nada se guarda hasta que lo aceptas.

### Diseño

Naranja sobre negro, con una cosa importante por pantalla. Las animaciones son cortas, no impiden
tocar y respetan «Reducir movimiento». El cristal se queda para los controles.

## Correcciones

- **IA:** «06:30» ya no se lee como las 18:30. Se entiende «hasta las 2 del día siguiente» y se
  pregunta con «de 12:00 a 10:00». Hay otros arreglos con horas como «17:15», «toda la mañana» y frases
  que piden dos cosas.
- **Notificaciones:** ya no se pierden ni se repiten por esperar a la IA. Lo pendiente se vuelve a
  intentar y, sin IA, casi nada es «importante» sin motivo. «Funciona» exige un aviso nuevo.
- **Secretaria:** los nombres de quien te escribe no llegan a la IA, al historial ni a las copias.
  La pantalla no se apaga mientras conversas y las respuestas no se mezclan con preguntas antiguas.
- **Calendario:** los fallos al guardar se avisan y no dejan nada a medias. La hora escrita manda
  sobre la del hueco tocado.
- **Audio:** un aviso de fase ya no debería cortarse al acabar la voz o el dictado, ni al volver a
  escuchar: el micrófono lo espera y no se enciende si cancelas. Si el aviso empieza con la
  secretaria o «Añadir por voz» ya escuchando, puede no oírse.
- **Copias:** se guardan más ajustes y, al restaurar, se releen el perfil y el filtro de mensajes.
- **Correo y calendarios suscritos:** si los cambias o quitas mientras se actualizan, se respeta lo
  que hayas hecho.
- **Spotify:** sigue conectado aunque su botón esté en «Más».
- **Lectura:** mejor contraste en lo pasado, texto más grande en Enfoque, tarjeta de recordar opaca
  y «Deshacer» con 30 segundos y botón de cerrar. VoiceOver anuncia más filas como botones.

## Cómo recoger las notificaciones

Hace falta **iOS 27**. Planaby no puede leerlas ni crear la automatización por ti, así que se hace
una vez por app:

1. En Planaby, abre **Ajustes › Guías paso a paso › Recoger notificaciones** y elige una app.
2. En Atajos, crea una automatización de **Notificación** para esa app, sin filtros.
3. Añade la acción **Filtrar notificación** de Planaby y pega el nombre de la app en «App».
4. Pon el título, el subtítulo y el texto de la notificación en sus campos.
5. Si aparece la opción, permite que se ejecute sin preguntar y con el iPhone bloqueado.
6. Pide que te escriban y vuelve a la guía: «Funciona» sale cuando llega de verdad.

Para Mensajes usa la guía **iMessage y SMS**. Si ya conectaste un correo por IMAP, no añadas también
su app, porque llegaría repetido.

**Límites:** los nombres de los botones en español y lo que pasa con el iPhone bloqueado o con una
Concentración están sin confirmar. El texto puede llegar recortado o vacío. Hay quien cuenta que no
llegan todas (en una prueba, 7 de 10), así que **no lo uses para avisos críticos**.

**Fuentes:** [MacStories](https://www.macstories.net/stories/ios-and-ipados-27-review/13/),
[Deflector](https://www.macstories.net/ios/deflector-turns-ios-27-notification-triggers-into-a-shortcut-launcher/),
[foro de Apple](https://developer.apple.com/forums/thread/852334),
[novedades de iOS 27](https://support.apple.com/en-ae/149045),
[automatizaciones de Apple](https://support.apple.com/guide/shortcuts/apdfbdbd7123/ios),
[WalletPal](https://walletpalapp.github.io/apple-shortcuts-notification-trigger.html),
[Beard.fm](https://wiki.beard.fm/how-tos/how-to-create-automations-that-trigger-from-app-notification) y
[WWDC26](https://developer.apple.com/videos/play/wwdc2026/310/?time=605).

## Qué se ha probado y qué no

- **En GitHub:** se compila la app con los widgets y se pasan todos los tests. Entre ellos hay 35
  frases con resultado exacto y 41 que no se deben decidir sin la IA. Si algo falla, no se publica.
- **Leyendo el código:** casi todo lo nuevo, con Ponytail, y una búsqueda automática de pantallas y
  funciones que nadie usa. No equivale a probar cada función en un iPhone.
- **Sin tests automáticos:** el guardado y reintento de notificaciones con la IA, los turnos de voz,
  el audio, el chat completo, las guías y el arrastre con «Deshacer».
- **Solo en el iPhone:** lo bien que entienden Apple Intelligence y Qwen, el aspecto, las
  animaciones, el arrastre, VoiceOver, el micrófono, el audio, los atajos, las guías y la batería.
  La lista empieza en «En el iPhone» de [V1_2.md](V1_2.md).

## Revisión de diseño de Apple

Se han leído el código y diez guías, pero **no se ha visto la app en marcha**. Las guías largas se
leyeron por sus apartados y reglas principales, no enteras. Todo está sin comprobar en el iPhone.

### Resumen

**Nota: buena, según el código.** La idea es una sola cosa importante por pantalla. Lo que se
recuerda es el anillo naranja sobre negro, igual antes y durante la sesión. No quedan fallos
críticos conocidos. Quedan abiertas una mejora media y dos bajas.

### Críticos (corregidos)

1. **La hora de lo pasado no se leía bien.**
   - **Qué:** tenía un contraste de 3,3:1 y hacen falta 4,5:1.
   - **Por qué:** `accessibility.md › Vision`.
   - **Arreglo:** ahora es de 4,9:1 en tus planes. En otros calendarios, el cálculo da 4,6:1 o más con
     cualquier color.
2. **El texto de Enfoque se quedaba pequeño.**
   - **Qué:** no pasaba del 194 %, y hay que poder llegar al menos al 200 %.
   - **Por qué:** `accessibility.md › Vision` y `typography.md › Supporting Dynamic Type`.
   - **Arreglo:** ahora llega al 235 %.
3. **VoiceOver no decía que algunas filas se podían tocar.**
   - **Qué:** pasaba en la lista del día y en la bandeja, que no se anunciaban como botones.
   - **Por qué:** `accessibility.md › Vision`, que pide describir la interfaz a VoiceOver.
   - **Arreglo:** ahora se anuncian como botones.

### Mejoras

1. **Media, mejorada: «Deshacer» desaparecía a los 7 segundos.**
   - **Por qué:** `accessibility.md › Cognitive` y `drag-and-drop.md › Best practices`: "Prefer letting
     people undo a drag-and-drop operation."
   - **Arreglo:** dura 30 segundos y tiene botón de cerrar. Conserva un límite para no pisar cambios
     posteriores.
2. **Media, corregida: la sugerencia de Enfoque era de cristal.**
   - **Por qué:** `liquid-glass.md › Where the material belongs`: "Don't use Liquid Glass in the content
     layer."
   - **Arreglo:** usa el mismo fondo que las demás tarjetas.
3. **Media, abierta: el cristal con «Reducir transparencia».**
   - **Qué:** Planaby no lo cambia por su cuenta y confía en el cristal del sistema.
   - **Por qué:** `liquid-glass.md › Review checklist`, punto 5.
   - **Arreglo:** probarlo en el iPhone y poner un fondo opaco solo si no se lee bien.
4. **Baja, abierta: algunos iconos tienen un tamaño fijo.**
   - **Qué:** por ejemplo, la bandeja y la música de Enfoque (17 y 18 pt). Tienen descripción y una
     zona de toque de 44 pt, pero no crecen con el texto.
   - **Por qué:** `typography.md › Supporting Dynamic Type`: "Increase the size of meaningful interface
     icons as font size increases."
   - **Arreglo:** usar estilos de texto si los iconos se ven pequeños en el iPhone.

### Diseño y estilo

- **Baja, abierta: la cifra grande usa un trazo fino.** `typography.md › Ensuring legibility` aconseja
  evitarlos. Es el estilo que ya tenía y se usa a un tamaño grande. Si cuesta leerla, el arreglo es
  usar un trazo normal.
- El color, la forma del anillo y las tarjetas se repiten en las pantallas revisadas.

### Lo que funciona

- **Lo secundario está en «Más» y solo se abre un panel a la vez:**
  `designing-for-ios.md › Best practices`, `layout.md › Visual hierarchy` y
  `sheets.md › Best practices`.
- **Los eventos y tareas que se arrastran también se pueden colocar de otra forma:**
  `drag-and-drop.md › Best practices`.
- **Las animaciones nuevas son cortas, no impiden tocar y respetan «Reducir movimiento»:**
  `motion.md › Best practices` y `motion.md › Providing feedback`.
- **«Sobre ti» se puede saltar y repetir desde Ajustes:** `onboarding.md › Best practices`.
- **El color no es la única pista en los bloques:** VoiceOver también dice el plan
  (`color.md › Inclusive color`).

### En el iPhone

Se buscaron los patrones principales de `code-audit.md › Liquid Glass in code` y los tamaños fijos de
`code-audit.md › iPhone Duo readiness in code`. No aparecieron cristal transparente, fondos opacos en
las barras, tamaños sacados de la pantalla ni diseños que dependan del modelo. No se revisó el resto
de la lista del iPhone Duo. Esta búsqueda no sustituye ver la app en distintos tamaños de pantalla.

## Informes de Ponytail

### Revisión final

**What this change does:** It adds a personal interview, an hourly day view with quick add, a calmer
Focus screen and step-by-step guides. It also fixes sound and backup problems. I assumed one person
using one iPhone.

**Should fix**

1. **The tapped time replaced the typed time** (`QuickAddSheet.swift`, `SimpleRequest.swift`) — fixed, with a test
   - **What this is:** Tapping a free gap opens quick add with that gap's start time.
   - **Problem:** If you tapped 10:00 and typed "Dentista 17:00", it used 10:00.
   - **Fix:** The gap's time is used only if you don't type or pick another.
   - **If we skip it:** Events can be saved at the wrong time.
2. **Chat text could show through the "remember this?" card** (`PlanChatView.swift`, `RememberCard`) — fixed
   - **What this is:** This card sits above the message box while the chat scrolls below it.
   - **Problem:** Its background was only 7% opaque. With a long chat, the two texts overlapped.
   - **Fix:** Put a solid black layer behind the card.
   - **If we skip it:** The question can be hard to read.

**Nice to have**

3. **The same visibility rule exists twice** (`PlanView.swift`, `SecretaryService.swift`) — open
   - **What this is:** Both files decide which plans and outside calendars to show.
   - **Problem:** If only one copy changes, Plan and the secretary can show different events.
   - **Fix:** Put the rule in one shared function.
   - **If we skip it:** It works today, but both copies must be changed together.
4. **An unused button** (`VoiceTaskPanel.swift`, `VoiceButton`) — deleted
   - **What this is:** An old microphone button. It was already unused before this release.
   - **Problem:** No screen shows it, so it is only extra code to maintain.
   - **Fix:** Delete it.
   - **If we skip it:** Nothing breaks, but the dead code stays.

After this review, three small changes were added: the microphone waits for a phase sound, two kinds
of rows are announced as buttons, and one card no longer uses glass. I checked every place that starts
or cancels listening. Closing a panel during the wait could have turned the microphone on, so
cancelling now prevents that. The last phrase is also cleared first, so it can't show during the
wait. This has no automated test, because it needs a real microphone.

I then read more of the older code: saved data, backups, reminders, plan saving, the timer, leaving
the app, phase notifications, the Live Activity, widgets, mail and outside calendars. I found and
fixed two bugs. A mail check could bring back an account you had just disconnected. A calendar
download could undo a change you made while it ran. Neither has an automated test, because both
need a real connection.

Verdict: Ship, if the final build and all tests pass.
Lean: the unused button is gone; a few more lines are possible with finding 3.
Not checked: anything that needs a real iPhone.

### Secretaria (revisión anterior, todo corregido)

1. **Must fix:** senders' names could reach later AI prompts, the chat history and backups. Those
   messages are now private.
2. **Must fix:** auto-lock could end a hands-free conversation. The screen now stays on.
3. **Should fix:** "Trabajo" could answer an old question. It now answers only the current one.
4. **Should fix:** after cancelling and tapping another button, the next phrase could be lost.
5. **Nice to have:** ongoing items in this week's agenda could show a past date. Fixed, with a test.

### Notificaciones (revisión anterior, todo corregido)

1. The guide could show a false "Funciona", and Mensajes could arrive twice. The guide now needs a
   new notification, and Mensajes has its own guide.
2. `MessageSource.title` was unused. It was deleted.
