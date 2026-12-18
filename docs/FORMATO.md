# Formatos de intercambio de Planaby

Planaby lee y escribe archivos que pueden leer las personas, otra IA y, más adelante, las apps de Windows y Android. Todas las fechas van en ISO 8601 y todos los identificadores son UUID.

## Exportar: `planaby.export/1`

Se genera desde Ajustes › Copias, importar y exportar › «Todo en JSON». Si eliges una carpeta en «Copia en iCloud Drive», se escribe también allí cada día como `Planaby.json`, junto a `Planaby.md`, que es el mismo contenido en Markdown.

```json
{
  "format": "planaby.export/1",
  "exported": "2027-01-01T08:00:00Z",
  "spaces": [{ "id": "…", "name": "Estudios", "mode": "work" }],
  "tasks": [{
    "id": "…", "title": "Tema 3", "space": "Estudios",
    "deadline": "2027-01-12T19:00:00Z",
    "focusMinutes": 240,
    "priority": "alta",
    "done": false,
    "notes": "Ejercicios 1 a 5"
  }],
  "notes": [{
    "id": "…", "title": "Fórmulas", "body": "…", "space": "Estudios",
    "task": "…", "pinned": true, "updated": "…",
    "attachments": [{ "name": "pizarra.jpg", "kind": "image", "text": "F = m·a" }]
  }],
  "schedules": { "work": { … }, "personal": { … } }
}
```

| Campo | Qué es |
|---|---|
| `tasks[].focusMinutes` | Minutos de concentración que Planaby reparte en bloques. `null` si la tarea solo tiene fecha límite. |
| `tasks[].priority` | Puede ser `baja`, `media` o `alta`. |
| `notes[].task` | El `id` de la tarea a la que va unida la nota, o `null`. |
| `attachments[].kind` | Puede ser `image`, `pdf`, `text` u `other`. |
| `attachments[].text` | El texto que se leyó del adjunto en el iPhone. El archivo en sí no se incluye: va en la copia de seguridad. |
| `schedules` | El horario de cada modo, en el formato `Availability` de la app. |

Las tareas y notas borradas no se exportan. Este archivo sirve para leer, no para restaurar: para restaurar está la copia de seguridad.

## Importar un plan de estudios

En Ajustes › Copias, importar y exportar › Plan de estudios, el botón «Copiar instrucciones para otra IA» copia este formato junto a sus reglas:

```json
{
  "asignaturas": [{
    "nombre": "Física",
    "tareas": [{ "titulo": "Tema 3: cinemática", "hasta": "2027-01-12", "horas": 4 }],
    "examenes": [{ "titulo": "Examen de física", "fecha": "2027-01-20", "desde": "09:00", "hasta": "11:00" }]
  }]
}
```

- **Tarea**:
  - `hasta` es el último día; vence a las 20:00 de ese día.
  - Si lleva `horas` (o `minutos`), es tiempo de concentración y se reparte en bloques; si no, solo tiene fecha límite.
  - Si no lleva `hasta`, la fecha se elige al revisar el plan.
- **Examen**: es un evento en el calendario del espacio elegido. Si no lleva hora, va de 9:00 a 11:00.
- **Lectura**:
  - Se ignora el texto que haya alrededor del JSON, como «```json».
  - Las fechas que no existen (un 30 de febrero) se avisan y no se añaden.
  - Se aceptan los nombres con o sin tilde (`título`, `exámenes`).
- **Sin repetir**: importar dos veces el mismo plan no añade nada nuevo. Se compara el mismo título, sin mayúsculas ni tildes, a la misma hora.

## Importar un calendario (.ics)

Los eventos de un archivo `.ics` que caen desde hoy hasta dentro de un año se añaden al espacio que elijas. Las repeticiones se añaden como eventos sueltos. Lo que ya está en ese espacio, con el mismo título a la misma hora, no se repite.

## Copia de seguridad (`format: 1`)

Es el JSON de Ajustes › Copias de seguridad, el mismo desde la 1.0. La 2.0 le añade campos opcionales, así que una copia antigua se sigue leyendo:

- `notes` (las notas);
- en `attachments`: `noteUID`, `uid` y `updatedAt`;
- en `tasks`: `schedulesBlocks`, `spaceID`, `updatedAt` y `deletedAt`;
- `blocks` (los bloques de concentración).

Hay dos formas de usarla:

- **Restaurar**: sustituye todo por lo que hay en la copia. Si la copia no trae notas, las notas actuales se quedan.
- **Importar una copia de la 1.2**: solo añade lo que falta (tareas, notas, eventos antiguos y sus adjuntos) y no borra nada. Los eventos antiguos se pasan después al calendario desde Ajustes › Pasar a la 2.0.

En los dos casos se guarda antes una copia de cómo estaba todo.
