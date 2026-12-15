// The IRPF rules the renta estimate, the renta wizard and the assistant use, taken from official sources: each fiscal
// year's scales and minimums (what the calculator applies) and the other rules as text for the AIs, every one with
// its source. `checked` is when they were last compared with those sources; the Renta page and the assistant show it.
// Only the state and the Comunidad de Madrid so far. A new year: add an entry with what changed, reuse what didn't,
// and check every figure.

export type Scale = [limit: number, rate: number][]
export type LawSource = { id: string, title: string, publisher: string, url: string, updated: string }
export type LawRule = { topic: string, text: string, source: string, ref: string }
export type RentaLaw = {
  /** The fiscal year these figures are for. */
  year: number
  checked: string
  sources: LawSource[]
  /** General scales, state and Madrid, and each half of the savings scale. [upper limit, rate], Infinity last. */
  state: Scale
  madrid: Scale
  savings: Scale
  /** Personal minimum, state and Madrid. */
  minimum: { state: number, madrid: number }
  /** Where the scales and the personal minimum come from: article and [source id]. */
  cite: { state: string, madrid: string, savings: string, minimum: string }
  rules: LawRule[]
}

const BOE_LIRPF = 'boe-lirpf'
const BOE_MADRID = 'boe-madrid'

const LEY49: LawSource = { id: 'boe-ley49-2002', title: 'Ley 49/2002 de mecenazgo (texto consolidado)', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2002-25039', updated: '20/12/2023' }
const MADRID_SOURCES: LawSource[] = [
  { id: BOE_MADRID, title: 'Decreto Legislativo 1/2010 de la Comunidad de Madrid, tributos cedidos (texto consolidado)', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOCM-m-2010-90068', updated: '10/07/2026' },
  { id: 'aeat-madrid-2025', title: 'Manual práctico Renta 2025: deducciones autonómicas de la Comunidad de Madrid', publisher: 'Agencia Tributaria', url: 'https://sede.agenciatributaria.gob.es/Sede/ayuda/manuales-videos-folletos/manuales-practicos/irpf-2025-deducciones-autonomicas/comunidad-madrid.html', updated: 'para el ejercicio 2025' }
]

// The same in 2025 and 2026: the state scale since 2021, Madrid's scale and minimums since 2023, the savings one since 2025.
const SCALES: Pick<RentaLaw, 'state' | 'madrid' | 'savings' | 'minimum' | 'cite'> = {
  state: [[12450, 0.095], [20200, 0.12], [35200, 0.15], [60000, 0.185], [300000, 0.225], [Infinity, 0.245]],
  madrid: [[13362.22, 0.085], [19004.63, 0.107], [35425.68, 0.128], [57320.40, 0.174], [Infinity, 0.205]],
  savings: [[6000, 0.095], [50000, 0.105], [200000, 0.115], [300000, 0.135], [Infinity, 0.15]],
  minimum: { state: 5550, madrid: 5956.65 },
  cite: {
    state: `art. 63.1 LIRPF [${BOE_LIRPF}]`,
    madrid: `art. 1 DLeg 1/2010 de Madrid [${BOE_MADRID}]`,
    savings: `arts. 66.1 y 76 LIRPF: 19 % hasta 6.000 €, 21 % hasta 50.000 €, 23 % hasta 200.000 €, 27 % hasta 300.000 €, 30 % el resto [${BOE_LIRPF}]`,
    minimum: `art. 57 LIRPF [${BOE_LIRPF}] y art. 2 DLeg 1/2010 [${BOE_MADRID}]`
  }
}

// State rules in force both years.
const STATE_RULES: LawRule[] = [
    { topic: 'Mínimo del contribuyente', text: '5.550 €; +1.150 € con más de 65 años y otros +1.400 € con más de 75.', source: BOE_LIRPF, ref: 'art. 57 LIRPF' },
    { topic: 'Mínimo por descendientes', text: '2.400 € el primero, 2.700 € el segundo, 4.000 € el tercero y 4.500 € el cuarto y siguientes; +2.800 € por cada menor de 3 años (en adopción o acogida, el año de inscripción y los dos siguientes). Hijos menores de 25 años o con discapacidad que convivan con el contribuyente, con rentas de hasta 8.000 € y que no declaren con más de 1.800 €. Si los dos progenitores tienen derecho, se reparte a partes iguales.', source: BOE_LIRPF, ref: 'arts. 58 y 61 LIRPF' },
    { topic: 'Mínimo por ascendientes', text: '1.150 € por ascendiente de más de 65 años o con discapacidad que conviva con el contribuyente al menos medio año y tenga rentas de hasta 8.000 €; +1.400 € si tiene más de 75.', source: BOE_LIRPF, ref: 'arts. 59 y 61 LIRPF' },
    { topic: 'Mínimo por discapacidad', text: 'Del contribuyente o de cada descendiente o ascendiente que dé derecho a mínimo: 3.000 € (grado del 33 al 64 %) o 9.000 € (65 % o más); +3.000 € por gastos de asistencia si necesita ayuda de terceros o tiene movilidad reducida, o un grado del 65 % o más.', source: BOE_LIRPF, ref: 'art. 60 LIRPF' },
    { topic: 'Cómo se aplica el mínimo', text: 'El mínimo personal y familiar se resta primero de la base liquidable general y lo que sobre, de la del ahorro: se calcula la cuota de la base con la escala y se le resta la cuota del mínimo con la misma escala.', source: BOE_LIRPF, ref: 'arts. 56, 63.1 y 66.1 LIRPF' },
    { topic: 'Qué va a la base del ahorro', text: 'Intereses, dividendos y demás rendimientos del capital mobiliario de los apartados 1 a 3 del art. 25, y las ganancias y pérdidas por vender o transmitir bienes (acciones, fondos, criptomonedas, inmuebles). Las ganancias que no vienen de una transmisión (premios, por ejemplo) van a la base general.', source: BOE_LIRPF, ref: 'art. 46 LIRPF' },
    { topic: 'Compensación de pérdidas del ahorro', text: 'Rendimientos del capital y ganancias/pérdidas patrimoniales se compensan primero entre sí cada uno; un saldo negativo de uno compensa el positivo del otro hasta el 25 % de este, y lo que quede se compensa en los cuatro años siguientes.', source: BOE_LIRPF, ref: 'art. 49 LIRPF' },
    { topic: 'Recompra de valores homogéneos', text: 'Una pérdida por vender valores no se puede integrar si se compraron valores homogéneos en los dos meses anteriores o posteriores; se integra cuando se vendan esos valores.', source: BOE_LIRPF, ref: 'arts. 25.2.b y 33.5.f LIRPF' },
    { topic: 'Reducción por rendimientos del trabajo', text: 'Con rendimiento neto del trabajo de hasta 14.852 € se reducen 7.302 €; entre 14.852 y 17.673,52 €, 7.302 − 1,75 × (rendimiento − 14.852); entre 17.673,52 y 19.747,5 €, 2.364,34 − 1,14 × (rendimiento − 17.673,52). Solo si las demás rentas (sin las exentas) no pasan de 6.500 €.', source: BOE_LIRPF, ref: 'art. 20 LIRPF' },
    { topic: 'Otros gastos del trabajo', text: '2.000 € generales; +2.000 € por movilidad geográfica (desempleado que acepta un trabajo en otro municipio, el año del traslado y el siguiente); +3.500 € para trabajadores activos con discapacidad (7.750 € con grado del 65 % o más, o con ayuda de terceros). Los gastos de defensa jurídica frente al empleador deducen hasta 300 €.', source: BOE_LIRPF, ref: 'art. 19.2 LIRPF' },
    { topic: 'Planes de pensiones', text: 'Las aportaciones reducen la base general hasta el menor de 1.500 € y el 30 % de los rendimientos netos del trabajo y actividades. Ese límite sube hasta 8.500 € más con las contribuciones de la empresa o las aportaciones del trabajador al mismo plan de empleo, según la escala del art. 5.3 TRLPFP. Al plan del cónyuge, hasta 1.000 € si este gana menos de 8.000 €. Lo que no se pudo reducir se arrastra cinco años.', source: BOE_LIRPF, ref: 'arts. 51 y 52 LIRPF' },
    { topic: 'Deducción por maternidad', text: '1.200 € al año por hijo menor de 3 años para madres (o el padre o tutor en los casos previstos) que trabajen dadas de alta con al menos 30 días cotizados o cobren paro al nacer el hijo; +1.000 € por gastos de guardería autorizada, hasta su coste. Se prorratea por meses y se cobra aunque la cuota sea cero.', source: BOE_LIRPF, ref: 'art. 81 LIRPF' },
    { topic: 'Familia numerosa y personas con discapacidad a cargo', text: '1.200 € al año por cada descendiente o ascendiente con discapacidad, por familia numerosa general (2.400 € especial, +600 € por cada hijo por encima del mínimo), por familia monoparental con dos hijos sin pensión de alimentos y por cónyuge con discapacidad y rentas de hasta 8.000 €. Requiere alta en la Seguridad Social, paro o pensión; se prorratea por meses y se cobra aunque la cuota sea cero.', source: BOE_LIRPF, ref: 'art. 81 bis LIRPF' },
    { topic: 'Donativos', text: 'A entidades de la Ley 49/2002 (ONG, fundaciones acogidas): 80 % de los primeros 250 € y 40 % del resto (45 % si se dona a la misma entidad tres años seguidos sin bajar). Otras fundaciones y asociaciones de utilidad pública: 10 %. Partidos políticos: 20 % hasta 600 €. La base no puede pasar del 10 % de la base liquidable.', source: 'boe-ley49-2002', ref: 'art. 19 Ley 49/2002; arts. 68.3 y 69.1 LIRPF' },
    { topic: 'Tributación conjunta', text: 'Reduce la base 3.400 € (matrimonio con o sin hijos) o 2.150 € (familia monoparental, si no se convive con el otro progenitor). Hay un solo mínimo del contribuyente por unidad familiar.', source: BOE_LIRPF, ref: 'art. 84 LIRPF' },
    { topic: 'Quién está obligado a declarar', text: 'No declaran quienes solo tienen rendimientos del trabajo de hasta 22.000 € de un pagador, o hasta 15.876 € si el segundo y siguientes pagadores suman más de 1.500 € (o hay pensión compensatoria, un pagador que no retiene o retención a tipo fijo), más hasta 1.600 € de capital y ganancias con retención y 1.000 € de imputaciones de inmuebles, letras del Tesoro o subvenciones de vivienda; tampoco quien solo tiene trabajo, capital, actividades y ganancias de hasta 1.000 € en total y pérdidas de menos de 500 €. Siempre declaran los autónomos y quien quiera aplicar reducciones por planes de pensiones o ciertas deducciones.', source: BOE_LIRPF, ref: 'art. 96 LIRPF' }
]

// Madrid's rules in force both years.
const MADRID_RULES: LawRule[] = [
    { topic: 'Madrid: mínimos propios', text: 'Para la cuota autonómica: contribuyente 5.956,65 € (+1.234,26 € con más de 65 años, +1.502,58 € más con más de 75); descendientes 2.575,85 €, 2.897,83 €, 4.400 € y 4.950 € (+3.005,16 € si es menor de 3 años); ascendientes 1.234,26 € (+1.502,58 € con más de 75); discapacidad 3.219,81 € o 9.659,44 € (grado del 65 % o más), +3.219,81 € por asistencia.', source: BOE_MADRID, ref: 'arts. 2 a 2 quater DLeg 1/2010' },
    { topic: 'Madrid: límites de renta de las deducciones', text: 'Nacimiento: base imponible (general + ahorro) de hasta 30.930 € individual o 37.322,20 € conjunta. Alquiler y acogimientos: hasta 26.414,22 € individual o 37.322,20 € conjunta. Nacimiento y alquiler, además: la unidad familiar no puede pasar de 61.860 €. Educación, cuidado de hijos, familia numerosa, subida del euríbor, vivienda por nacimiento y despoblación: la base de toda la unidad familiar no puede pasar de 30.930 € por miembro. Es la base imponible, antes de las reducciones por planes de pensiones: aportar a un plan no ayuda a cumplir estos límites.', source: BOE_MADRID, ref: 'art. 18 DLeg 1/2010' },
    { topic: 'Madrid: nacimiento o adopción', text: '721,70 € por hijo el año del nacimiento o la adopción y los dos siguientes; en partos múltiples, +721,70 € por hijo el primer año.', source: BOE_MADRID, ref: 'art. 4 DLeg 1/2010' },
    { topic: 'Madrid: alquiler de la vivienda habitual', text: 'Menores de 40 años: 30 % del alquiler pagado, máximo 1.237,20 €, si el alquiler supera el 20 % de la base imponible y la fianza está depositada en la Agencia de Vivienda Social.', source: BOE_MADRID, ref: 'arts. 8 y 18 DLeg 1/2010' },
    { topic: 'Madrid: gastos educativos', text: 'Por hijos con mínimo por descendientes: 15 % de escolaridad (infantil, obligatoria, FP básica) e idiomas y 5 % de uniformes. Máximo 412,40 € por hijo, 927,90 € si hay gastos de escolaridad y 1.031 € en el primer ciclo de infantil (0–3 años).', source: BOE_MADRID, ref: 'art. 11 DLeg 1/2010' },
    { topic: 'Madrid: empleada de hogar para cuidar hijos o mayores', text: '25 % de las cotizaciones a la Seguridad Social de una persona del hogar, máximo 463,95 € (40 % y 618,60 € en familia numerosa), los meses con un hijo menor de 3 años, un mayor dependiente o una persona con discapacidad a cargo.', source: BOE_MADRID, ref: 'art. 11 bis DLeg 1/2010' },
    { topic: 'Madrid: cuidado de ascendientes', text: '515,50 € por cada ascendiente de más de 65 años o con discapacidad por el que se aplique el mínimo por ascendientes.', source: BOE_MADRID, ref: 'art. 7 bis DLeg 1/2010' },
    { topic: 'Madrid: hipoteca de jóvenes', text: 'Menores de 30 años: 25 % de los intereses de la hipoteca de su vivienda habitual, máximo 1.031 €.', source: BOE_MADRID, ref: 'art. 12 DLeg 1/2010' },
    { topic: 'Madrid: subida del euríbor', text: '25 % de los intereses de la hipoteca de la vivienda habitual que excedan de los que se pagarían con el euríbor de diciembre de 2022, máximo 300 €, si la vivienda costó hasta 390.000 €.', source: BOE_MADRID, ref: 'art. 10 DLeg 1/2010' },
    { topic: 'Madrid: préstamos para estudios', text: '100 % de los intereses de préstamos para estudios universitarios de Grado, Máster o Doctorado.', source: BOE_MADRID, ref: 'art. 12 bis DLeg 1/2010' },
    { topic: 'Madrid: familia numerosa', text: 'El año en que se obtiene el título y los dos siguientes: 50 % de la cuota autonómica (máximo 6.186 € individual, 12.372 € conjunta); 100 % en categoría especial (máximo 12.372 € / 24.744 €).', source: BOE_MADRID, ref: 'art. 13 bis DLeg 1/2010' },
    { topic: 'Madrid: dos o más hijos e ingresos bajos', text: 'Con dos o más descendientes con mínimo y bases imponibles que sumen hasta 24.744 €: 10 % de la cuota autonómica que quede tras las demás deducciones.', source: BOE_MADRID, ref: 'art. 14 DLeg 1/2010' },
    { topic: 'Madrid: donativos', text: '15 % de lo donado a fundaciones inscritas en el registro de la Comunidad de Madrid con fines culturales, asistenciales, educativos o sanitarios, y a clubes deportivos; base máxima del 10 % de la base liquidable.', source: BOE_MADRID, ref: 'arts. 9 y 18.3 DLeg 1/2010' },
    { topic: 'Madrid: propietarios que alquilan', text: '10 % de los gastos de conservación, contratos, seguros de impago y certificados energéticos de viviendas alquiladas, máximo 154,65 €; 1.000 € por vivienda vacía al menos un año que se alquila ese año.', source: BOE_MADRID, ref: 'arts. 8 bis y 8 ter DLeg 1/2010' },
    { topic: 'Madrid: jóvenes', text: 'Menores de 35 años que se dan de alta como autónomos por primera vez: 1.031 €. Menores de 35 que se mudan a un municipio de menos de 2.500 habitantes comprando o alquilando su vivienda habitual: 1.000 € ese año y el siguiente.', source: BOE_MADRID, ref: 'arts. 16 y 10 bis DLeg 1/2010' }
]

export const LAWS: RentaLaw[] = [
  {
    year: 2025,
    checked: '2026-12-15',
    sources: [
      { id: BOE_LIRPF, title: 'Ley 35/2006 del IRPF, texto vigente a final de 2025', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2006-20764&tn=1&p=20251224', updated: '24/12/2025' },
      LEY49,
      { id: 'aeat-novedades-2025', title: 'Manual práctico Renta 2025: guía de las principales novedades', publisher: 'Agencia Tributaria', url: 'https://sede.agenciatributaria.gob.es/Sede/ayuda/manuales-videos-folletos/manuales-practicos/irpf-2025/guia-principales-novedades.html', updated: 'para el ejercicio 2025' },
      ...MADRID_SOURCES
    ],
    ...SCALES,
    rules: [
      ...STATE_RULES,
      { topic: 'Deducción por rendimientos del trabajo (salario mínimo) 2025', text: '340 € si los rendimientos íntegros del trabajo por cuenta ajena no pasan de 16.576 € (el salario mínimo de 2025); entre 16.576 y 18.276 €, 340 − 0,2 × (rendimientos − 16.576). Solo si las demás rentas (sin las exentas) no pasan de 6.500 €; con el límite de la cuota que corresponde a esos rendimientos.', source: BOE_LIRPF, ref: 'DA 61ª LIRPF (añadida por la Ley 5/2025 con efectos desde el 01/01/2025)' },
      { topic: 'Otras deducciones estatales de 2025', text: 'Obras de mejora de la eficiencia energética de viviendas: 20 % (base máxima 5.000 € al año) si reducen al menos un 7 % la demanda de calefacción y refrigeración, 40 % (7.500 €) si reducen al menos un 30 % el consumo de energía primaria no renovable, y 60 % (5.000 € al año) por rehabilitación energética del edificio residencial en que está la vivienda. Vehículo eléctrico nuevo comprado en 2025: 15 % de su valor, base máxima 20.000 €; punto de recarga: 15 %, base máxima 4.000 €. En 2025 aún no hay deducción estatal por alquiler (llega en octubre de 2026).', source: BOE_LIRPF, ref: 'DA 50ª y 58ª LIRPF' },
      { topic: 'Campaña de la renta 2025', text: 'Del 8 de abril al 30 de junio de 2026 (hasta el 25 de junio si se domicilia el pago). El pago se puede dividir en dos: 60 % al presentar y 40 % hasta el 5 de noviembre de 2026.', source: 'aeat-novedades-2025', ref: 'Manual práctico Renta 2025' },
      ...MADRID_RULES
    ]
  },
  {
    year: 2026,
    checked: '2026-12-15',
    sources: [
      { id: BOE_LIRPF, title: 'Ley 35/2006 del IRPF (texto consolidado)', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2006-20764', updated: '25/11/2026' },
      { id: 'boe-lirpf-da61-2026', title: 'Ley del IRPF, disposición adicional 61ª en su redacción para 2026', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2006-20764&b=224&tn=1&p=20260219', updated: '19/02/2026' },
      { id: 'boe-rdl29-2026', title: 'Real Decreto-ley 29/2026, de 6 de octubre, de vivienda (nueva deducción estatal por alquiler)', publisher: 'BOE', url: 'https://www.boe.es/buscar/act.php?id=BOE-A-2026-20823', updated: '13/11/2026' },
      LEY49,
      { id: 'aeat-novedades-2026', title: 'IRPF: novedades de normativa 2026', publisher: 'Agencia Tributaria', url: 'https://sede.agenciatributaria.gob.es/Sede/irpf/novedades-impuesto/novedades-normativa-2026.html', updated: '26/11/2026' },
      { id: 'aeat-rdl38-2026', title: 'Novedades del Real Decreto-ley 38/2026 (deducción por rendimientos del trabajo en 2027)', publisher: 'Agencia Tributaria', url: 'https://sede.agenciatributaria.gob.es/Sede/irpf/novedades-impuesto/novedades-normativa-2026/real-decreto-ley-38-2026.html', updated: '26/11/2026' },
      ...MADRID_SOURCES,
      { id: 'cm-irpf-2027', title: 'Díaz Ayuso anuncia una nueva rebaja de medio punto del IRPF', publisher: 'Comunidad de Madrid', url: 'https://www.comunidad.madrid/noticias/2026/01/26/diaz-ayuso-anuncia-nueva-rebaja-medio-punto-irpf-ahorrara-otros-500-millones-madrilenos', updated: '26/01/2026' }
    ],
    ...SCALES,
    rules: [
      ...STATE_RULES,
      { topic: 'Deducción por rendimientos del trabajo (salario mínimo) 2026', text: '590,89 € si los rendimientos íntegros del trabajo por cuenta ajena no pasan de 17.094 €; entre 17.094 y 20.048,45 €, 590,89 − 0,2 × (rendimientos − 17.094). Solo si las demás rentas (sin las exentas) no pasan de 6.500 €; con el límite de la cuota que corresponde a esos rendimientos.', source: 'boe-lirpf-da61-2026', ref: 'DA 61ª LIRPF (redacción del RDL 5/2026)' },
      { topic: 'Nueva deducción estatal por alquiler de vivienda habitual', text: 'En vigor desde el 08/10/2026: 10 % del alquiler pagado en el año por la vivienda habitual si la base imponible es inferior a 33.007,20 €. Base máxima 11.630 € con base imponible de hasta 23.007,20 €; por encima, 11.630 − 1,163 × (base imponible − 23.007,20). Ni el contribuyente ni su unidad familiar pueden tener otra vivienda a menos de 50 km durante al menos medio año. Se aplica entera sobre la cuota estatal. Las aportaciones a planes de pensiones no bajan la base imponible. La norma no aclara si cuenta el alquiler pagado en 2026 antes del 8 de octubre.', source: 'boe-rdl29-2026', ref: 'art. 68.6 LIRPF (RDL 29/2026)' },
      { topic: 'Paro y obligación de declarar', text: 'Desde 2026, cobrar el paro ya no obliga por sí solo a declarar.', source: 'aeat-novedades-2026', ref: 'RDL 3/2026' },
      { topic: 'Otras deducciones estatales de 2026', text: 'Obras de mejora de eficiencia energética en vivienda hechas hasta el 31/12/2026; compra de vehículo eléctrico y punto de recarga, prorrogada a 2026; nueva deducción por instalaciones de autoconsumo renovable acabadas y pagadas en 2026: 10 % (20 % en edificios residenciales), base máxima 5.000 €.', source: 'aeat-novedades-2026', ref: 'DA 50ª, 58ª y 62ª LIRPF' },
      { topic: 'Ya aprobado para 2027', text: 'La deducción por rendimientos del trabajo sube a 1.033,58 € con rendimientos de hasta 18.004 € y se anula en 23.171,89 €. No se aplica al ejercicio 2026.', source: 'aeat-rdl38-2026', ref: 'DA 61ª LIRPF (RDL 38/2026)' },
      ...MADRID_RULES,
      { topic: 'Madrid: estudios de jóvenes que trabajan (nueva en 2026)', text: 'Menores de 30 años de alta al menos 300 días del año que estudien un Grado universitario oficial o FP de grado superior: 50 % de la matrícula, máximo 400 €.', source: BOE_MADRID, ref: 'art. 12 ter DLeg 1/2010 (Ley 6/2025)' },
      { topic: 'Madrid: anunciado para 2027', text: 'La Comunidad ha anunciado otra rebaja de medio punto en su escala del IRPF a partir de 2027; aún no está en la ley y no cambia el ejercicio 2026.', source: 'cm-irpf-2027', ref: 'anuncio de 26/01/2026' }
    ]
  }
]

/** The rules for a fiscal year: its own entry, else the closest one before it, else the first. */
export const lawFor = (year: number) => LAWS.findLast(l => l.year <= year) ?? LAWS[0]!

const pct = (r: number) => `${(r * 100).toLocaleString('es-ES', { maximumFractionDigits: 2 })} %`
const scaleText = (s: Scale) => s.map(([limit, rate], i) => `${pct(rate)} ${Number.isFinite(limit) ? `hasta ${limit.toLocaleString('es-ES')} €` : 'el resto'}`).join(', ')

/** The rules as text for a model's prompt, each with its source, and the sources with their links. */
export function lawText(l: RentaLaw) {
  return `NORMATIVA IRPF DEL EJERCICIO ${l.year} (Estado y Comunidad de Madrid; cifras comprobadas el ${l.checked} en fuentes oficiales; cítalas por su título y enlace):
- Escala general estatal: ${scaleText(l.state)} (${l.cite.state})
- Escala general de la Comunidad de Madrid: ${scaleText(l.madrid)} (${l.cite.madrid})
- Escala del ahorro (cada mitad, estatal y autonómica): ${scaleText(l.savings)} (${l.cite.savings})
- Mínimo personal: ${l.minimum.state.toLocaleString('es-ES')} € estatal, ${l.minimum.madrid.toLocaleString('es-ES')} € en Madrid (${l.cite.minimum})
${l.rules.map(r => `- ${r.topic}: ${r.text} (${r.ref}) [${r.source}]`).join('\n')}
FUENTES:
${l.sources.map(s => `[${s.id}] ${s.title} · ${s.publisher} · ${s.url} (actualizada ${s.updated})`).join('\n')}`
}
