// Catálogo de guías públicas (SEO) de Rinde Más.
// Fuente única para el índice /guias, los enlaces relacionados y llms.txt.

export const GUIAS_FECHA_PUBLICACION = '2026-12-29';

export const guias = [
    {
        slug: 'app-para-presupuesto-venezuela',
        titulo: 'App para presupuesto en Venezuela: qué debe tener y cómo elegirla',
        resumen: 'Por qué fallan las apps extranjeras en Venezuela, cómo saber si una app es confiable y qué revisar antes de instalar.',
        minutos: 6,
        fecha: '2026-12-31',
    },
    {
        slug: 'porcentaje-tasa-del-dia-venezuela',
        titulo: 'Cómo calcular porcentajes con la tasa del día en Venezuela',
        resumen: 'Saca el porcentaje de diferencia (brecha) entre BCV y USDT o aplica recargos y descuentos en bolívares con calculadora gratis.',
        minutos: 5,
        fecha: '2026-12-31',
    },
    {
        slug: 'control-de-gastos-bolivares-y-dolares',
        titulo: 'Cómo llevar el control de gastos en bolívares y dólares',
        resumen: 'Un método simple para registrar compras en Bs., USD y USDT sin perder la cuenta de la tasa.',
        minutos: 6,
    },
    {
        slug: 'presupuesto-familiar-venezuela',
        titulo: 'Cómo hacer un presupuesto familiar en Venezuela',
        resumen: 'Arma tu presupuesto por quincena, separa los gastos fijos y calcula cuánto puedes gastar por día.',
        minutos: 7,
    },
    {
        slug: 'calcular-iva-factura-venezuela',
        titulo: 'Cómo calcular el IVA de una factura en Venezuela',
        resumen: 'Qué significan la (E) y la (G) en tu factura, cómo sacar la base y el IVA del 16 % y calculadora gratis.',
        minutos: 5,
    },
    {
        slug: 'lista-de-mercado-con-precios',
        titulo: 'Lista del mercado con precios: cómo hacerla y gastar menos',
        resumen: 'Cómo armar la lista del mercado, comparar precios entre comercios y saber si algo subió.',
        minutos: 6,
    },
    {
        slug: 'en-que-se-me-va-la-quincena',
        titulo: '¿En qué se me va la quincena? Cómo descubrirlo en 7 días',
        resumen: 'El Pago Móvil hace invisibles los gastos pequeños. Un reto de 7 días para ver a dónde va tu dinero.',
        minutos: 5,
    },
];

export function getGuia(slug) {
    const guia = guias.find((g) => g.slug === slug);
    if (!guia) throw new Error(`Guía no registrada en src/data/guias.js: ${slug}`);
    return guia;
}

export function getGuiasRelacionadas(slug, max = 3) {
    return guias.filter((g) => g.slug !== slug).slice(0, max);
}
