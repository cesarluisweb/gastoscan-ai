# Bitácora y Respuestas para Solicitud de Acceso a Producción (Google Play)

Este documento registra los datos, interacciones y cambios técnicos ocurridos durante la prueba cerrada de 14 días para responder el cuestionario oficial de Google Play Console al solicitar el acceso a producción.

---

## 1. Datos de la Prueba Cerrada

* **Identificador de la App:** `com.cesarluis.rindemas` (Rinde Más: Control de Gastos).
* **Pista de prueba:** Cerrada (Closed Testing).
* **Grupo de evaluadores:** `rinde-mas-evaluadores@googlegroups.com` (Google Groups).
* **Fecha de inicio (Ronda 1, Día 1 con 12 evaluadores aceptados):** 20 de octubre de 2026.
* **Rondas completadas:** 3 ciclos de prueba cerrada (20/10–04/11, 05/11–20/11 y 21/11–09/12/2026).
* **Fecha de envío de la 3.ª solicitud (aprobada):** 9 de diciembre de 2026, 10:41 AM.
* **Estado actual:** **APROBADA ✅ el 10 de diciembre de 2026, 11:33 AM** (~25 horas de revisión). Pendiente promover `749 (1.6.0)` a Producción (`REL-05` en `ROADMAP.md`).

---

## 2. Respuestas Oficiales Aprobadas en Google Play Console (3.ª Solicitud — 09/12/2026)

### Sección 1: Información sobre tu prueba cerrada

1. **¿Cómo reclutaste usuarios para tu prueba cerrada?**
   > Recluté familiares, amigos, contactos por WhatsApp y usuarios en Reddit residentes en Venezuela que manejan gastos en bolívares y dólares. Participaron con distintos teléfonos Android coordinados mediante un Grupo de Google. No contraté servicios de testers.

2. **¿Cómo de fácil te ha resultado reclutar testers para tu aplicación?**
   > *Opción seleccionada:* Ni difícil ni fácil.

3. **Describe las interacciones que has recibido de los testers durante la prueba cerrada:**
   > Participaron 17 dispositivos activos usando registro en Bs/USD, escaneo de facturas, presupuestos, calculadora cambiaria, lista de compras y el asistente. Actualizaron a v1.5.0 (739) y v1.6.0 (749). El uso se acercó al cotidiano, con más atención a validar mejoras.

4. **Resume los comentarios que has recibido de los testers e indica cómo los has recogido:**
   > Recogí comentarios por reseñas privadas de Play Store (5 recibidas y respondidas en consola), WhatsApp, Grupo de Google y correo. Pidieron separar USD BCV y USDT, función para duplicar gastos repetitivos, corrección de fechas/IVA en facturas y un aviso diario de tasa.

---

### Sección 2: Sobre tu aplicación

1. **¿A qué audiencia va dirigida tu aplicación?**
   > Va dirigida a personas y familias en Venezuela que manejan sus finanzas cotidianas en un entorno bimonetario (bolívares y dólares), y que necesitan registrar gastos diarios, consultar tasas oficiales del BCV y planificar presupuestos mensuales sin depender de conexiones bancarias complejas.

2. **Describe cómo tu aplicación aporta valor a los usuarios:**
   > Simplifica la economía bimonetaria permitiendo registrar compras en segundos mediante escaneo de facturas con IA y conversión automática con tasa oficial BCV. Funciona sin internet (local-first) con almacenamiento seguro en el teléfono, ofreciendo control de presupuestos sin fricción.

3. **¿Cuántas descargas esperas que tenga tu aplicación durante el primer año?**
   > *Opción seleccionada:* Entre 0 y 10.000.

---

### Sección 3: Preparación para producción

1. **¿Qué cambios has realizado en tu aplicación basándote en lo que has aprendido durante tu prueba cerrada?**
   > Publiqué v1.5.0 (739) y v1.6.0 (749) en prueba cerrada: agregué Duplicar gasto (pedido por un tester), notificación diaria de tasa BCV/USDT, calculadora cambiaria, consejos en Inicio, corrección de IVA en facturas largas y compatibilidad de pantalla en el manifiesto.

2. **¿Cómo decidiste que tu aplicación estaba lista para pasar a producción?**
   > Tras 3 ciclos de prueba cerrada con actividad sostenida en las últimas semanas, 5 comentarios privados atendidos en consola y tasa de fallos percibidos en 0,00% en Play Console. La v1.6.0 supera pruebas automáticas en CI y el modo sin conexión fue validado en dispositivo.

---

### Sección 4: Pruebas adicionales

1. **¿Qué has hecho de forma diferente esta vez?**
   > Amplié el grupo activo a 17 dispositivos, coordiné uso real por WhatsApp y avisos en la app, respondí los 5 comentarios privados en Play Console y publiqué 2 versiones nuevas (739 y 749) con mejoras pedidas por los testers (Duplicar gasto y aviso diario de tasa BCV).

---

## 3. Registro Cronológico Completo (3 Rondas → Aprobación)

| Ronda / Hito | Fecha | Métricas / Resultado | Acción técnica o correctiva |
| :--- | :--- | :--- | :--- |
| **Ronda 1** | 20/10 – 04/11/2026 | 14 días con 12 evaluadores en `1.0.4 (534)`. 1.ª solicitud enviada el 04/11. | Rechazada el 05/11 (*"necesita más pruebas"*): sin actualizaciones publicadas dentro de la pista cerrada. |
| **Ronda 2** | 05/11 – 20/11/2026 | Se subió `1.5.0 (669)` el 05/11. Base instalada cayó a 7–8; **0 dispositivos activos del 14 al 20 nov**; 3 comentarios sin responder en consola. | 2.ª solicitud enviada el 20/11; rechazada el 21/11 (*"Testers were not engaged"*). |
| **Ronda 3 (Semana 1)** | 21/11 – 30/11/2026 | Subida `1.5.0 (739)` el 23/11; reclutamiento por WhatsApp y Canal oficial; 5/5 comentarios privados respondidos en consola (2 nuevos en `739`: Yonathan Rengel y José Marcano); 4 avisos push espaciados + alerta diaria BCV. | Pico de 7–8 dispositivos activos diarios; base instalada subió a 16–19 dispositivos; tasa de fallos percibidos `0,00%`. |
| **Ronda 3 (Semana 2)** | 01/12 – 09/12/2026 | Subida `1.6.0 (749)` el 02/12 con **Duplicar gasto** (petición de Andrés), aviso diario BCV (`RET-02`), rescate IVA (`AI-06`) y `REL-03`. Actividad diaria continua del 1 al 8 dic (3–6/día); **17 dispositivos activos al mes (`+31%`)**; **0 pendientes** en Contenido de la aplicación. | 3.ª solicitud enviada el **09/12/2026 (10:41 AM)**. |
| **Aprobación ✅** | **10/12/2026 (11:33 AM)** | **Google Play otorgó acceso a Producción** (*"Your app has been granted Google Play production access"*). | Siguiente paso: promover `749 (1.6.0)` a Producción (`REL-05` en `ROADMAP.md`). |
