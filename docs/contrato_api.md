# Contrato de la API

Cómo habla la app con el sistema de Telyser (Laravel). Tiene dos partes:

1. **El piloto:** el día del técnico. Es lo que ya usa la app y lo que ya responde el sistema.
2. **[Después del piloto](#después-del-piloto):** Por validar, Mis trabajos, editar el plan, Rutas y recuperar la contraseña desde la app. Son una propuesta: el sistema todavía no las tiene, y sus pantallas solo salen en la demostración.

Reglas para todo:

- Las rutas empiezan en `/api/v1`. Se manda y se recibe JSON (los archivos, `multipart/form-data`), con `Authorization: Bearer <token>`, menos al pedir el acceso.
- Las horas viajan en **UTC (ISO 8601)**. La app las muestra en America/Mexico_City.
- **La app nunca recibe precios ni montos.** Del cliente solo sabe si tiene saldo vencido.
- Los archivos de `assets/mock/` son ejemplos de este contrato.

## Rutas del piloto

| Ruta | Para qué |
|---|---|
| `POST /auth/token` · `DELETE /auth/token` | Entrar y salir |
| `GET /me` | Quién entró |
| `POST /password` | Cambiar la contraseña |
| `GET /settings` | Parámetros de la empresa |
| `GET /my-day?date=` | El día completo del técnico, para trabajar sin señal |
| `POST /events` | Lo que hizo, en lote |
| `POST /visits/{id}/media` | Fotos, video y firma |
| `GET /products/search?q=` | Productos para un extra, sin precio |
| `GET /notifications` · `POST /notifications/read` | Avisos |
| `POST /devices` · `DELETE /devices` | Registrar el teléfono para notificaciones push. El sistema ya la tiene; la app todavía no la usa |

## Errores

| Código | Cuándo | Qué hace la app |
|---|---|---|
| 401 | El acceso venció o se cerró | Sale a la pantalla de entrada con el aviso "Tu sesión expiró". La cola no se borra |
| 403 | No tiene permiso, o la visita ya no es suya | Muestra el mensaje |
| 413 | El archivo pesa demasiado | Si es una foto, la reduce y prueba una vez más |
| 422 | Datos inválidos | Muestra el mensaje |
| 429, 5xx | El sistema está ocupado o falló | Espera y vuelve a intentar |

El cuerpo trae `message` (el texto para mostrar) y, según el caso, `code` (un código que no cambia) o `errors` (un mensaje por campo).

En `POST /events`, una acción que el sistema no acepta **no es un error HTTP**: va en `rejected`.

## Entrar y salir

### POST /auth/token
```json
{ "email": "tecnico@ejemplo.com", "password": "…", "device_name": "Android", "code": "123456" }
```
`code` solo se manda si la cuenta tiene verificación en dos pasos. Sin él, el sistema responde 422 con `errors.code` y la app lo pide.

Respuesta (201):
```json
{ "token": "…",
  "user": { "id": 7, "name": "Pedro", "email": "tecnico@ejemplo.com",
            "role": { "name": "tecnico", "label": "Técnico" }, "permissions": [] } }
```
- Correo o contraseña incorrectos, cuenta dada de baja o correo sin verificar: 422 con el mensaje.
- El token se guarda en el llavero del teléfono. **Caduca a los 30 días sin usarse**; mientras se use, sigue.
- Dar de baja a la persona cierra todos sus accesos. Cambiar la contraseña cierra los de los demás teléfonos.
- `permissions` podrá traer `engineer` y `dispatch` después del piloto. Hoy llega vacío.

`DELETE /auth/token` cierra solo el acceso de este teléfono (204). `GET /me` devuelve el mismo `user`, dentro de `data`.

### Sesión vencida
La cola no se borra: se manda cuando **la misma persona** vuelva a entrar (`user.id` igual). Si entra otra cuenta, la app rechaza esa sesión.

### POST /password
```json
{ "current_password": "…", "new_password": "…" }
```
- 204 si quedó. Este teléfono sigue dentro; los demás se cierran.
- 422 con `code: "wrong_password"` si la actual no es correcta.
- 422 con `code: "weak_password"` si la nueva no cumple (largo mínimo `password_min_length`, y distinta de la actual).

La contraseña olvidada se recupera en la página web: la app abre `<servidor>/forgot-password`.

## GET /settings
Parámetros que cambian por decisión de la empresa. La app los baja al abrir, los guarda y **nunca** los escribe fijos en el código.
```json
{ "office_phone": "3220000000", "office_lat": 20.6420, "office_lng": -105.2190,
  "wait_base_min": 10, "wait_per_km_min": 1,
  "min_client_contacts": 1, "min_office_calls": 1,
  "arrival_radius_m": 150, "arrival_dwell_s": 60,
  "undo_seconds": 10, "credit_authorization_wait_min": 10,
  "photo_target_kb": 300, "video_max_s": 60, "password_min_length": 8 }
```
- `wait_base_min` + `wait_per_km_min` por kilómetro: lo que se espera antes de poder irse cuando nadie abre.
- `min_office_calls` llega en 0 si la oficina no tiene teléfono: no hay a quién llamar.
- `office_lat` y `office_lng` pueden ser `null`. La primera ruta del día sale de ahí.
- `arrival_radius_m`: una llegada más lejos que esto se registra igual, y la orden lo dice.
- `password_min_length`: la app lo revisa antes de enviar; quien decide es el sistema.
- `routing_base_url` (opcional; el sistema todavía no la manda): servidor de rutas por calles compatible con OSRM. Sin ella, el mapa dibuja líneas rectas. El servidor público de demostración de OSRM no es para producción.
- El material que Telyser absorbe **no** se manda: el sistema lo aplica solo.

## GET /my-day?date=YYYY-MM-DD
El día del usuario, completo. Sin `date`, hoy. Trae las visitas de esa fecha y, si es hoy, las que quedaron abiertas otro día.
```json
{ "date": "2026-10-06", "generated_at": "2026-10-06T13:02:11Z",
  "technician": { "id": 7, "name": "Pedro" },
  "visits": [ { …visita… } ] }
```

### Visita
Un trabajo puede tener varias visitas: Día 1, Día 2…

| Campo | Tipo | Notas |
|---|---|---|
| `id` | int | Es el `visit_id` de las acciones y los archivos |
| `order` | int | Las que tienen hora, por hora; al final, las de "Durante el día" |
| `status` | `pending` · `en_route` · `on_site` · `done` | |
| `result` | `finished` · `continue` · `blocked` · `no_answer` · null | Solo si `status = done` |
| `scheduled_at` | UTC · null | `null` = **Durante el día** (sin hora) |
| `day_number` | int | "Día N", sin total: el trabajo puede extenderse |
| `responsible` | bool | `false` = acompaña: sube fotos, deja notas, pide ayuda y marca "Me retiro". **Solo quien es responsable** mueve y cierra la visita |
| `companions` | `[{id, name}]` | |
| `arrived_at`, `left_at` | UTC · null | |
| `km_from_previous` | null | La app calcula la distancia |
| `client` | `{id, name, overdue, tier}` | `overdue` = saldo vencido (sí o no). `tier` = `A`, `B`, `C` o null |
| `place` | ver abajo | |
| `job` | ver abajo | |

### Lugar
`{ id, name, address, lat, lng, estimated_km_from_office, access_notes, contact }`, con `contact = { name, role, phone, authorized }` o `null`. `authorized` = puede pedir extras. `name` ya incluye al cliente. `lat`, `lng` y `estimated_km_from_office` pueden ser `null`.

### Trabajo
| Campo | Tipo | Notas |
|---|---|---|
| `id`, `folio` | int, string | La orden de servicio |
| `type` | `installation` · `corrective` · `preventive` | |
| `priority` | `normal` · `urgent` | |
| `coverage` | `paid` · `warranty` · `policy` | Quién paga |
| `status` | `scheduled` · `in_progress` · `done` | |
| `description` | string | |
| `conformity` | `signature` · `name` · `none` | Qué se le pide a quien recibe al terminar |
| `requires_final_photo` | bool | Si hace falta la foto de cómo quedó |
| `plan` | `{ notes, items, sketch }` | En el piloto solo trae `items` |
| `plan_summary`, `engineer`, `warranty_guide`, `block` | null | Después del piloto |
| `close_mode` | `on_site` | |

`plan.items` es la lista de salida: `{ id, kind, text, quantity, product_id }`, con `kind` `material` o `tool`. El día 2 ya trae descontado lo que se usó el día 1.

## POST /events
Manda la cola **en orden**. Repetir un envío es seguro: el sistema reconoce el `uuid`.
```json
{ "events": [
  { "uuid": "7d3c…", "type": "arrived", "visit_id": 101,
    "occurred_at": "2026-10-06T14:20:07Z", "tz": "America/Mexico_City",
    "payload": { "mode": "manual", "lat": 20.7002, "lng": -105.2943 } } ] }
```
```json
{ "accepted": ["7d3c…"], "duplicates": [],
  "rejected": [{ "uuid": "91aa…", "code": "not_your_visit", "message": "Esta visita ya no es tuya." }] }
```
- La app da por enviado lo que viene en `accepted` y en `duplicates`. Lo de `rejected` no se vuelve a mandar: se le muestra al técnico con su mensaje.
- Una acción rechazada no detiene a las demás.
- `code`: `not_your_visit` · `not_responsible` · `unknown_type` · `invalid_data`.
- Se guarda **la hora en que pasó**, no la hora en que llegó. Si el reloj del teléfono va más de 5 minutos adelantado, o la acción tiene más de 7 días, se anota la hora de llegada y la orden lo dice.
- Máximo 500 acciones por envío. La app manda de 100 en 100.

### Las acciones

| Acción | Datos (`payload`) | Qué hace el sistema |
|---|---|---|
| `departure_confirmed` | `{}` | La visita queda En camino |
| `missing_items` | `items: [{id, text, kind}]` | Avisa a quien lleva el almacén y a quien administra las órdenes. No impide salir |
| `items_obtained` | `item_ids: [1, 4]` | Lo quita de los faltantes |
| `arrived` | `mode`, `lat`, `lng` (pueden faltar) | En sitio, con hora y lugar |
| `no_answer_reported` | `{}` | Avisa a la oficina, una vez |
| `client_contacted` | `channel: call · whatsapp` | Registra el intento |
| `office_called` | `{}` | Registra el intento |
| `no_answer_confirmed` | `{}` | Cierra la visita; la orden vuelve a "Por programar" |
| `extra_added` | ver abajo | Lo anota en la orden y descuenta el material |
| `request_added` | ver abajo | Crea la actividad de cotizarlo |
| `route_delay_reported` | `minutes`, `reason`, `extra_name` | Avisa a quien administra las órdenes |
| `warranty_documented` | `cause`, `serial` | Lo guarda en la orden |
| `finished` | ver abajo | Termina la orden |
| `continue_tomorrow` | ver abajo | Cierra el día; la orden vuelve a "Por programar" |
| `blocked` | ver abajo | Cierra la visita y avisa según el motivo |
| `left_site` | `{}` | Quien acompaña se retiró; la visita sigue |
| `help_requested` | `{}` | Queda anotado: el técnico pidió ayuda por WhatsApp |
| `note_added` | `text` | Agrega una nota, también con la visita cerrada |

El sistema también acepta `photo_added` y `authorization_requested` (solo las anota). La app todavía no las manda.

La app ignora con tolerancia un tipo que no conoce.

`extra_added`:
```json
{ "name": "Cámara IP 4 MP", "product_id": 301, "quantity": 1, "unit": "piece",
  "source": "own_stock", "reason": "client_asked",
  "requested_by": "authorized_contact", "requester_name": "Ing. Ramírez",
  "not_installed": false }
```
- `unit`: `piece` · `service`. `source`: `job_reserved` · `own_stock` · `bought_on_route`. `reason`: `client_asked` · `site_required`.
- `product_id` es `null` si el técnico escribió el nombre a mano: Administración le pone el producto y el precio.
- Un equipo para un cliente con saldo vencido no se instala: la app manda `request_added`. Si de todos modos llega ya instalado, el sistema lo registra y avisa a Administración y a Cobranza.

`request_added`: `description` y `origin` (`other_person` · `credit_hold` · `cannot_do_now`), más los datos del extra si nació de uno, o `requester_text` si se creó con "Solicitud después". Sus fotos se suben con `event_uuid` = el `uuid` de esta acción.

`finished` (todo es opcional; depende de lo que pide el trabajo):
```json
{ "received_by_name": "Ing. Ramírez", "received_by_role": "Mantenimiento",
  "signature_uuid": "b81f…",
  "materials_used": [{ "id": 2, "text": "Cámaras IP", "product_id": 301, "quantity": 3 }],
  "extras_confirmed_by": "Ing. Ramírez", "extras_confirmed_role": "Mantenimiento" }
```
- `signature_uuid` es el archivo de la firma, que se sube aparte. Mientras faltan archivos, la orden dice "Faltan archivos por subir".
- Si no había quien recibiera, `received_by_name` no va, y la orden lo dice.

`continue_tomorrow`:
```json
{ "materials_used": [{ "id": 2, "text": "Cámaras IP", "product_id": 301, "planned": 8, "used": 4 }],
  "left_on_site": "4 cámaras en el cuarto de mantenimiento",
  "missing": "Cámaras del segundo piso y configurar el grabador",
  "laid_cable": true }
```
La fecha del siguiente día la pone Administración.

`blocked`: `{ "reason": "incident", "incident_kind": "accident", "note": "…" }`
- `reason`: `missing_material` · `site_differs` · `cannot_solve` · `client` · `incident` · `other`.
- `incident_kind`: `safety` · `property_damage` · `accident`, solo con `incident`; si no, `null`. Un accidente o un daño abre un caso en el sistema.

`warranty_documented`: `cause` es `defect` · `humidity_salt` · `impact` · `power_surge` · `tampering` · `unknown`. `serial` puede ser `null` si solo se fotografió la etiqueta.

## POST /visits/{id}/media
Un archivo por petición, en `multipart/form-data`. Van después de las acciones y pueden llegar con la visita ya cerrada.

| Campo | Notas |
|---|---|
| `uuid` | Lo genera el teléfono. Repetirlo no duplica: 201 la primera vez, 200 después |
| `kind` | `progress` · `final` · `signature` · `warranty` · `warranty_serial` · `damage` · `request` · `cabling_video` |
| `file` | Hasta 10 MB; la firma, 1 MB; el video, 100 MB. Si pesa más, 413 con `code: "file_too_large"` |
| `taken_at` | Cuándo se tomó (UTC) |
| `event_uuid` | La acción a la que pertenece, si aplica |

El video del cableado espera Wi-Fi, salvo que el técnico decida mandarlo con sus datos.

## GET /products/search?q=
```json
{ "products": [{ "id": 301, "name": "Cámara IP 4 MP", "unit": "piece", "is_equipment": true }] }
```
Hasta 20, sin precio. `is_equipment` decide la regla del saldo vencido. Sin señal no hay sugerencias: el técnico escribe el nombre.

## Avisos

### GET /notifications
Los de los últimos 30 días, hasta 100.
```json
{ "notifications": [{
  "id": "01a2a1b3-c22b-71cc-9c6c-682ed7ad9f31", "type": "route_changed",
  "title": "Te asignaron OS-2610-021", "body": "Hotel Bahía — 6 de octubre, 10:00",
  "created_at": "2026-10-05T14:05:00Z", "read": false, "visit_id": 101 }] }
```
- `id` es **texto**. `title` y `body` ya vienen escritos.
- `type`: `route_changed` y otros. Un tipo que la app no conoce se muestra igual, con un ícono genérico.

### POST /notifications/read
`{ "ids": ["01a2…"] }` responde `{ "updated": 1 }`. Un id que no existe o ya leído se ignora.

---

# Después del piloto

**Propuesta. El sistema todavía no tiene estas rutas** y sus pantallas solo salen en la demostración. Antes de programarlas hay que volver a acordarlas.

## Plan completo del ingeniero
En `job.plan`, además de la lista de salida:
```json
{ "notes": "El cable entra por el plafón del pasillo…",
  "items": [{ "id": 1, "kind": "material", "text": "Cámaras IP", "quantity": 8, "product_id": 301 },
            { "id": 4, "kind": "tool", "text": "Escalera de 6 m", "quantity": 1, "product_id": null }],
  "sketch": { "image": "https://…/croquis.png", "aspect_ratio": 1.5,
              "pins": [{ "id": 1, "label": "C1", "x": 0.13, "y": 0.68, "note": "…" }] } }
```
- `sketch.aspect_ratio` = ancho / alto, para colocar los pines sin leer la imagen.
- `x` y `y` van de 0 a 1 sobre la imagen (0,0 = esquina superior izquierda), así no dependen del tamaño de pantalla.

## Por validar (ingeniero)

Requiere el permiso `engineer` (si no, 403). Todo necesita señal: **no pasa por la cola**.

### GET /api/v1/review
Trabajos terminados por otros técnicos que esperan validación.
```json
{ "jobs": [{
  "id": 17, "folio": "TEL-2610-017", "type": "corrective", "coverage": "warranty",
  "client": "Restaurante El Faro", "place": "Restaurante El Faro", "technician": "Marco",
  "closed_at": "2026-10-07T19:10:00Z", "notes": "…",
  "photos": [{ "id": 4, "kind": "warranty", "src": "https://…/foto.jpg", "caption": "…" }],
  "extras": [{ "name": "Conector RJ45", "quantity": 3, "not_installed": false }],
  "warranty": { "cause": "unknown", "serial": "SN-77123", "verdict": null },
  "plan": null } ] }
```
- `photos[].kind`: los mismos tipos de archivo de arriba. `src` es una URL.
- `warranty` es `null` si el trabajo no es de garantía. `cause` es la causa que eligió el técnico y `verdict` el dictamen del ingeniero (`null` = todavía no).
- `plan` tiene el mismo formato que `job.plan` (o `null` si no existía).
- Una garantía con `cause = unknown` y `verdict = null` **no se puede validar** hasta dictaminarla.

### POST /api/v1/jobs/{id}/review
Un solo endpoint, tres formas:
```json
{ "result": "validated" }
{ "result": "returned", "note": "Falta la foto del grabador grabando" }
{ "result": "verdict", "cause": "humidity_salt" }
```
- `returned` exige `note` no vacía (si no, 422). Al regresar, el servidor genera la solicitud de otra visita para el jefe de ruta.
- `verdict` usa los mismos valores de `cause` que `warranty_documented`. El trabajo sigue en la lista, ya dictaminado.
- `validated` sobre una garantía sin dictaminar responde 422.
- Si el trabajo ya no está pendiente (alguien más lo resolvió), responde 409 y la app vuelve a pedir la lista.

## Mis trabajos (técnico)

### GET /api/v1/my-jobs
Trabajos que el técnico ya terminó y lo que el ingeniero decidió de cada uno. Solo lectura; necesita señal y **no pasa por la cola**. Cualquier usuario autenticado lo puede pedir (devuelve solo los suyos).
```json
{ "jobs": [{
  "id": 21, "folio": "TEL-2610-021", "type": "installation",
  "client": "Hotel Bahía", "place": "Hotel Bahía — lobby",
  "closed_at": "2026-10-08T20:15:00Z",
  "review_status": "returned",
  "engineer": "Tono", "reviewed_at": "2026-10-08T22:05:00Z",
  "engineer_note": "Falta la foto del grabador grabando…" } ] }
```
- `review_status`: `to_validate` · `validated` · `returned`. La app lee un valor desconocido como `to_validate`.
- `engineer_note`: la nota que escribió el ingeniero al regresar el trabajo (`POST /api/v1/jobs/{id}/review` con `returned`). Es `null` si el trabajo no fue regresado.
- `engineer` y `reviewed_at` son `null` mientras el trabajo esté `to_validate`.
- La app ordena la lista: regresados, por validar y validados; dentro de cada grupo, lo más reciente primero. El servidor puede mandarla en cualquier orden y debe limitarla a un periodo razonable (por ejemplo, los últimos 30 días).

## Editar el plan (ingeniero)

### PUT /api/v1/jobs/{id}/plan
Reemplaza el plan completo del trabajo. Requiere el permiso `engineer` (si no, 403). Necesita señal: **no pasa por la cola**.
```json
{ "notes": "El cable entra por el plafón del pasillo…",
  "items": [{ "id": 1, "kind": "material", "text": "Cámaras IP", "quantity": 8, "product_id": 301 },
            { "id": 9, "kind": "tool", "text": "Escalera de 6 m", "quantity": 1, "product_id": null }],
  "sketch": { "image": "https://…/croquis.png", "aspect_ratio": 1.5,
              "pins": [{ "id": 1, "label": "C1", "x": 0.13, "y": 0.68, "note": "…" }] } }
```
- El cuerpo tiene el mismo formato que `job.plan`. `notes` y `sketch` pueden ser `null`.
- La app manda el plan **completo**: lo que no venga se borra. Los renglones y pines nuevos llevan un `id` temporal (mayor que los existentes); el servidor lo ignora y asigna los suyos.
- La app no cambia `sketch.image` ni `aspect_ratio`: reenvía los que recibió. La imagen se sube desde la web.
- Respuesta: el plan tal como quedó, con el mismo formato.
- 422 si algún renglón o pin trae el texto vacío, o una cantidad menor o igual a cero.
- Después de guardar, la app vuelve a pedir `GET /api/v1/my-day` para que todos los dispositivos vean el plan nuevo.

## Rutas (jefe de ruta)

Requieren el permiso `dispatch` (si no, 403). Necesitan señal: **no pasan por la cola**. La app arma el tablero con cuatro lecturas (decisions, today de hoy, today de mañana y unassigned) y puede crear y mover visitas (ver más abajo).

### GET /api/v1/dispatch/decisions
Lo que requiere la decisión del jefe. El servidor escribe el título y el detalle.
```json
{ "decisions": [{
  "id": 2, "kind": "blocked", "job_folio": "TEL-2610-017",
  "title": "Detenido: Restaurante El Faro",
  "detail": "Falta el grabador. Se espera a Axel. Lleva 2 días.",
  "created_at": "2026-10-28T16:00:00Z" }] }
```
- `kind`: `urgent` · `blocked` · `continue_proposed` · `returned` · `route_delay` · `out_of_order`. La app lee un valor desconocido como "otro" y lo muestra igual. Las urgencias van arriba; el resto, de lo más nuevo a lo más viejo.

### GET /api/v1/dispatch/today?date=YYYY-MM-DD
Las rutas de todos los técnicos en un día (sin `date`, hoy; "Mañana" usa el día siguiente).
```json
{ "technicians": [{
  "id": 7, "name": "Pedro",
  "visits": [{ "id": 101, "status": "done", "result": "continue", "day_number": 1,
               "client": "Hotel Bahía", "place": "Hotel Bahía — torre 2",
               "scheduled_at": "2026-10-29T14:00:00Z" }] }] }
```
- `visits` va en el orden que decidió el técnico. `status` y `result` son los de `my-day`. La app calcula el estado del técnico ("En sitio en…", "En camino a…", "Libre") con sus visitas.

### GET /api/v1/dispatch/unassigned
Trabajos aprobados sin visita, con el semáforo.
```json
{ "unassigned": [{
  "id": 42, "folio": "TEL-2610-042", "type": "installation", "priority": "normal",
  "client": "Colegio Horizonte", "place": "Colegio Horizonte — dirección",
  "lights": { "client_confirmed": "ok", "deposit_paid": "blocked", "balance": "ok",
              "material_ready": "ok", "access": "warning" },
  "can_schedule": false }] }
```
- `lights`: cinco luces con valor `ok` · `warning` · `blocked`. Una luz que falta o un valor desconocido se lee como `warning`.
- `can_schedule`: si el trabajo ya se puede programar (por ejemplo, un anticipo en `blocked` no deja). Si no viene, la app solo lo bloquea cuando alguna luz está en `blocked`.

### Crear y mover visitas
Las dos acciones del jefe de ruta. Requieren el permiso `dispatch` y no pasan por la cola.

**POST /api/v1/visits** — programa un trabajo por asignar.
```json
{ "job_id": 42, "date": "2026-10-30", "technician_id": 7, "companion_ids": [8, 9], "urgent": false }
```
- `date` es solo el día (`YYYY-MM-DD`). `technician_id` es el responsable; no puede estar también en `companion_ids`.
- El orden dentro de la ruta **no se manda**: lo elige el técnico.
- `urgent: true` la mete en la ruta de hoy como urgencia y el técnico responsable recibe un aviso (`GET /api/v1/notifications`).
- 201 con la visita creada. 409 si el trabajo ya no está pendiente (otra persona lo programó). 422 si el semáforo no lo permite (`can_schedule: false`) o la fecha ya pasó.

**PATCH /api/v1/visits/{id}** — mueve una visita a otro día y/o a otro técnico.
```json
{ "date": "2026-10-31", "technician_id": 8 }
```
- Cada campo es opcional: la app solo manda lo que cambió. El orden en la ruta tampoco se manda.
- 409 si la visita ya empezó (en camino, en sitio o cerrada) o ya no existe.
- Si la visita estaba confirmada con el cliente (`client_confirmed: true` en `dispatch/today`), el servidor avisa a administración para que le avise al cliente. La app solo lo informa al jefe.

`dispatch/today` ahora trae por visita `client_confirmed` (bool), y las decisiones de tipo `urgent` traen `job_id`, para poder meter esa urgencia en una ruta.

## Recuperar la contraseña desde la app

No llevan `Authorization`. Tampoco pasan por la cola.

**POST /api/v1/password/forgot** — `{ "login": "pedro" }` (usuario o teléfono). El servidor manda un código al teléfono registrado. **Siempre responde igual**, exista o no el usuario, para no revelar quién tiene cuenta.
```json
{ "code_length": 6, "password_min_length": 8 }
```
- La app usa estos dos números para validar lo que se escribe (no los escribe fijos). El código vence a los pocos minutos y hay que limitar los intentos por usuario y por teléfono.
- "Reenviar código" vuelve a llamar esta ruta.

**POST /api/v1/password/reset** — `{ "login": "pedro", "code": "123456", "new_password": "…" }`
- 204 si todo está bien. El servidor invalida el código y las sesiones abiertas del usuario.
- 422 con `code: "invalid_reset_code"` si el código no es correcto, ya venció o el usuario no existe (la misma respuesta en los tres casos). La app dice "El código no es correcto o ya venció" y deja pedir otro.
- 422 con `code: "weak_password"` si la contraseña nueva no cumple las reglas.
