<script setup lang="ts">
// How to run your own financeBites: the full image (Compose: accounts, MongoDB, Parse, Redis) and Lite (one container,
// data in the browser), plus connecting the Apple app and building from source. Same facts as the README.
definePageMeta({ layout: 'site' })
const { t } = useI18n()
useSeoMeta({
  title: t('Autoaloja financeBites · Guía'),
  description: t('Cómo arrancar financeBites en tu servidor con Docker: la versión completa, con cuentas y base de datos, y Lite, que guarda tus nóminas en el navegador.')
})

const toc = [
  { label: t('¿Cuál elijo?'), to: '#elige' },
  { label: t('financeBites completa'), to: '#completa' },
  { label: t('financeBites Lite'), to: '#lite' },
  { label: t('La app de iPhone y Mac'), to: '#app' },
  { label: t('Desde el código'), to: '#codigo' }
]

const compare = [
  { label: t('Para quién'), full: t('Tú y quien invites, desde cualquier sitio'), lite: t('Solo tú, en tu ordenador') },
  { label: t('Cuentas'), full: t('Sí; la primera es la del admin'), lite: t('No') },
  { label: t('Dónde se guardan tus nóminas'), full: t('En tu servidor (MongoDB); los PDF, en MongoDB o en un bucket S3'), lite: t('En tu navegador') },
  { label: t('IA'), full: t('Cualquier API compatible con OpenAI: OpenAI, OpenRouter, LiteLLM, Ollama, LM Studio…'), lite: t('Compatible con OpenAI, Anthropic, LiteLLM, tu plan de ChatGPT o IBM Bob') },
  { label: t('App de iPhone y Mac'), full: t('Se conecta a tu servidor'), lite: t('No se conecta: usa la app con iCloud') },
  { label: t('Qué arranca'), full: t('La app, Parse Server, MongoDB y Redis'), lite: t('Un contenedor') },
  { label: t('En internet'), full: t('Sí, detrás de HTTPS'), lite: t('No: solo en tu máquina') }
]

const COMPOSE = 'oci://docker.io/elrumo/financebites-compose'
</script>

<template>
  <UContainer>
    <UPage>
      <UPageHeader
        :headline="t('Guía')"
        :title="t('Autoaloja financeBites')"
        :description="t('Dos imágenes de Docker: la completa, con cuentas y base de datos, y Lite, que guarda tus nóminas en el navegador. Elige una y arráncala con un comando.')"
        :ui="{ title: 'display', root: 'pt-10 sm:pt-14' }"
      />

      <UPageBody class="doc space-y-16 pb-16">
        <section id="elige" class="scroll-mt-24">
          <h2>{{ t('¿Cuál elijo?') }}</h2>
          <p>{{ t('Si quieres usarla desde el móvil, con la app de iPhone y Mac o con más personas, la completa. Si solo quieres mirar tus nóminas en tu ordenador, Lite.') }}</p>
          <div class="surface mt-6 overflow-x-auto">
            <table class="w-full min-w-[36rem] text-left text-sm">
              <thead>
                <tr class="border-b border-default">
                  <th scope="col" class="w-1/4 px-4 py-3 font-medium text-muted"><span class="sr-only">{{ t('Característica') }}</span></th>
                  <th scope="col" class="px-4 py-3 font-semibold text-highlighted">{{ t('Completa') }}</th>
                  <th scope="col" class="px-4 py-3 font-semibold text-highlighted">{{ t('Lite') }}</th>
                </tr>
              </thead>
              <tbody>
                <tr v-for="row in compare" :key="row.label" class="border-b border-default last:border-0 align-top">
                  <th scope="row" class="px-4 py-3 font-medium text-toned">{{ row.label }}</th>
                  <td class="px-4 py-3 text-muted">{{ row.full }}</td>
                  <td class="px-4 py-3 text-muted">{{ row.lite }}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section id="completa" class="scroll-mt-24">
          <h2>{{ t('financeBites completa') }}</h2>
          <p>{{ t('Necesitas Docker con Compose 2.34 o posterior, el que trae Docker Desktop.') }}</p>

          <ol class="steps">
            <li>
              <h3>{{ t('Arráncala') }}</h3>
              <CodeBlock :code="`docker compose -f ${COMPOSE} up -d`" />
              <p>{{ t('Descarga y arranca la app, Parse Server, MongoDB y Redis como el proyecto financebites. No hay nada que configurar: la clave maestra de Parse se crea al primer arranque y se guarda en un volumen, nunca en una imagen.') }}</p>
            </li>
            <li>
              <h3>{{ t('Configúrala en /setup') }}</h3>
              <p>
                <I18nText k="Abre {url}. Hasta que exista la primera cuenta, todas las páginas llevan a /setup, que te pide:">
                  <template #url><code>http://localhost:3000</code></template>
                </I18nText>
              </p>
              <ul>
                <li><strong>{{ t('Tu cuenta') }}</strong>: {{ t('nombre, email y contraseña. Será la del admin, la única que puede volver a estos ajustes (Cuenta › Servidor).') }}</li>
                <li><strong>{{ t('La IA') }}</strong> ({{ t('opcional') }}): {{ t('la URL base de una API compatible con OpenAI, su clave y el modelo; «Probar conexión» lista los modelos. Sin IA puedes entrar e importar copias en JSON, pero no leer PDF.') }}</li>
                <li><strong>{{ t('Dónde van los PDF') }}</strong>: {{ t('en MongoDB, sin nada más, o en un bucket S3 (AWS S3, Cloudflare R2, MinIO, RustFS…). La app lo comprueba escribiendo y borrando un objeto pequeño, y el bucket puede ser privado.') }}</li>
                <li><strong>{{ t('Otras cuentas') }}</strong>: {{ t('si otras personas pueden registrarse. Está desactivado de serie.') }}</li>
              </ul>
              <UAlert
                color="warning"
                variant="subtle"
                icon="i-lucide-triangle-alert"
                :title="t('Termina /setup antes de abrir el puerto')"
                :description="t('Hasta que exista una cuenta, quien abra la página primero se convierte en admin.')"
              />
            </li>
            <li>
              <h3>{{ t('Publícala con HTTPS') }}</h3>
              <p>{{ t('Para entrar desde fuera de casa o conectar la app de iPhone y Mac, pon un proxy inverso con HTTPS delante del puerto 3000: Caddy, Traefik, nginx o Dokploy. La app solo se conecta por https. Con Caddy, por ejemplo:') }}</p>
              <CodeBlock code="caddy reverse-proxy --from nominas.ejemplo.es --to localhost:3000" />
            </li>
          </ol>

          <h3>{{ t('Actualizar') }}</h3>
          <CodeBlock :code="`docker compose -f ${COMPOSE} up -d --pull always`" />
          <p>{{ t('Cuando hay una imagen nueva en Docker Hub, el admin ve un aviso con este comando. Tus datos siguen en los volúmenes del proyecto.') }}</p>

          <h3>{{ t('Registros y parada') }}</h3>
          <CodeBlock code="docker compose -p financebites logs -f app" />
          <CodeBlock code="docker compose -p financebites down" />
          <UAlert
            color="error"
            variant="subtle"
            icon="i-lucide-database"
            :title="t('Cuida tus volúmenes')"
            :description="t('Tus datos viven en los volúmenes mongo-data y secrets. Nunca añadas -v a down ni -y a up: borrarías o recrearías esos volúmenes.')"
          />

          <h3>{{ t('Otro puerto') }}</h3>
          <p>
            <I18nText k="Guarda el archivo de Compose, cambia {port} por el puerto que quieras y arranca ese archivo (también para actualizar, con {pull}):">
              <template #port><code>3000:3000</code></template>
              <template #pull><code>--pull always</code></template>
            </I18nText>
          </p>
          <CodeBlock :code="`docker compose -f ${COMPOSE} config > financebites.yml\ndocker compose -f financebites.yml up -d`" />
        </section>

        <section id="lite" class="scroll-mt-24">
          <h2>{{ t('financeBites Lite') }}</h2>
          <p>{{ t('Un solo contenedor, sin cuentas ni base de datos: tus nóminas se quedan en tu navegador.') }}</p>

          <ol class="steps">
            <li>
              <h3>{{ t('Arráncala') }}</h3>
              <CodeBlock code="docker run -d --name financebites -p 3000:3000 --restart unless-stopped -v financebites-data:/app/.data elrumo/financebites-lite" />
              <p>{{ t('El volumen solo guarda tu inicio de sesión de ChatGPT, si lo usas.') }}</p>
            </li>
            <li>
              <h3>{{ t('Elige tu IA') }}</h3>
              <p>
                <I18nText k="Abre {url}. La primera visita te pide la IA; después la cambias en Ajustes:">
                  <template #url><code>http://localhost:3000</code></template>
                </I18nText>
              </p>
              <ul>
                <li><strong>{{ t('Compatible con OpenAI') }}</strong>: {{ t('OpenAI, OpenRouter, Ollama, LM Studio u otra, con su URL (vacía, la oficial), tu clave y los modelos que quieras ofrecer. Anthropic y LiteLLM, igual.') }}</li>
                <li><strong>{{ t('Tu plan de ChatGPT') }}</strong>: {{ t('sin clave, con «Continuar con ChatGPT». Abre la app en la misma máquina (localhost o 127.0.0.1), porque OpenAI te devuelve ahí.') }}</li>
                <li><strong>{{ t('Tu cuenta de IBM Bob') }}</strong>: {{ t('con un pequeño puente junto a Bob Shell, que necesita Node.js 22.15 o posterior. Ajustes › IBM Bob te guía; deja el terminal abierto mientras uses la IA:') }}</li>
              </ul>
              <CodeBlock :code="'npm install -g @ibm/bob\ncurl -fsSO http://localhost:3000/bob-bridge.mjs && node bob-bridge.mjs'" />
              <UAlert color="info" variant="subtle" icon="i-lucide-cpu" :title="t('Modelos en tu Mac')">
                <template #description>
                  <I18nText k="Desde el contenedor, Ollama está en {ollama} y LM Studio en {lmstudio}.">
                    <template #ollama><code>http://host.docker.internal:11434/v1</code></template>
                    <template #lmstudio><code>http://host.docker.internal:1234/v1</code></template>
                  </I18nText>
                </template>
              </UAlert>
              <p>{{ t('¿Quieres mirar antes? «Ver demo» enseña dos años de nóminas inventadas, sin IA ni PDF.') }}</p>
            </li>
            <li>
              <h3>{{ t('Guarda una copia') }}</h3>
              <p>{{ t('Las nóminas viven en tu navegador: otro navegador o perfil empieza vacío, y borrar los datos del sitio las borra. Guarda una copia de vez en cuando con Ajustes › Exportar copia; se recupera con Subir nóminas › JSON.') }}</p>
              <p>{{ t('El servidor no guarda nada: lee cada PDF, quita tu IBAN y tu DNI, lo manda a tu IA con tu clave y te devuelve el resultado.') }}</p>
            </li>
          </ol>

          <h3>{{ t('Actualizar') }}</h3>
          <p>{{ t('En cada carga, la app mira si hay una imagen nueva en Docker Hub y te da el comando para actualizar. Usa siempre el mismo puerto: el navegador guarda los datos por dirección, y en otro la verías vacía.') }}</p>
          <UAlert
            color="warning"
            variant="subtle"
            icon="i-lucide-triangle-alert"
            :title="t('Solo en tu máquina')"
            :description="t('Quien llegue a Lite puede hacer que llame a cualquier URL con cualquier clave. No la pongas en internet: para eso está la completa.')"
          />
        </section>

        <section id="app" class="scroll-mt-24">
          <h2>{{ t('La app de iPhone y Mac') }}</h2>
          <p>{{ t('FinBites funciona sola, con tus datos en iCloud, o conectada a tu financeBites completa.') }}</p>
          <ol class="steps">
            <li>
              <h3>{{ t('Instálala desde TestFlight') }}</h3>
              <p>{{ t('En iPhone, iPad o Mac, con iOS 26.4 o macOS 26.4 o posterior.') }}</p>
              <UButton :to="TESTFLIGHT_URL" target="_blank" :label="t('Prueba la beta en TestFlight')" icon="i-lucide-apple" />
            </li>
            <li>
              <h3>{{ t('Elige tu servidor') }}</h3>
              <p>
                <I18nText k="Al empezar, elige «En mi servidor de financeBites» y escribe su dirección con https, por ejemplo {url}.">
                  <template #url><code>https://nominas.ejemplo.es</code></template>
                </I18nText>
              </p>
            </li>
            <li>
              <h3>{{ t('Entra con tu cuenta') }}</h3>
              <p>{{ t('Verás las nóminas que ya tienes en la web. La app guarda una copia para abrir al instante y funcionar sin conexión, y puede usar la IA de tu servidor.') }}</p>
            </li>
          </ol>
          <p>{{ t('Lite no tiene cuentas, así que la app no se conecta a ella: elige «En este dispositivo» y tus datos irán a tu iCloud. Los ajustes del servidor se cambian en la web.') }}</p>
        </section>

        <section id="codigo" class="scroll-mt-24">
          <h2>{{ t('Desde el código') }}</h2>
          <p>{{ t('Todo está en GitHub: la web, el servidor y la app. Para construir tus propias imágenes:') }}</p>
          <CodeBlock :code="`git clone ${GITHUB_URL}.git\ncd finance-bites\ndocker build -t financebites .\ndocker build --build-arg LITE=1 -t financebites-lite .`" />
          <p>{{ t('Para desarrollar Lite, con Bun:') }}</p>
          <CodeBlock :code="'bun install\nLITE=1 bun run dev'" />
          <p>{{ t('La completa necesita también MongoDB, Parse y Redis: el README explica cómo arrancarlos.') }}</p>
          <UButton :to="GITHUB_URL" target="_blank" :label="t('Ver el código en GitHub')" icon="i-lucide-github" color="neutral" variant="outline" />
        </section>
      </UPageBody>

      <template #right>
        <nav class="sticky top-[calc(var(--ui-header-height)+2rem)] pt-14 max-lg:hidden">
          <UPageLinks :title="t('En esta página')" :links="toc" />
        </nav>
      </template>
    </UPage>
  </UContainer>
</template>

<style scoped>
/* The guide's text in the app's type, without a prose plugin. */
.doc h2 { font-size: 1.5rem; line-height: 2rem; font-weight: 600; letter-spacing: -0.03em; color: var(--ui-text-highlighted); }
@media (min-width: 40rem) { .doc h2 { font-size: 1.875rem; line-height: 2.25rem; } }
.doc h3 { margin: 2rem 0 0.75rem; font-size: 1.125rem; line-height: 1.75rem; font-weight: 600; letter-spacing: -0.02em; color: var(--ui-text-highlighted); }
.doc p, .doc ul { margin-block: 0.75rem; line-height: 1.75rem; color: var(--ui-text-toned); }
.doc ul { list-style: disc; padding-left: 1.25rem; }
.doc ul > li + li { margin-top: 0.5rem; }
.doc ul > li::marker { color: var(--ui-text-dimmed); }
.doc strong { font-weight: 600; color: var(--ui-text-highlighted); }
/* Code blocks, alerts and the table, spaced like paragraphs. */
.doc :is(section, li) > div { margin-block: 0.75rem; }
.doc code { border-radius: 0.25rem; background: var(--ui-bg-elevated); padding: 0.125rem 0.3rem; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.85em; color: var(--ui-text-highlighted); white-space: nowrap; }

/* Numbered steps: the number in a circle beside each step's title (the title's top margin collapses out of the li). */
.steps { counter-reset: step; margin-top: 1.5rem; }
.steps > li { counter-increment: step; position: relative; padding-left: 2.75rem; }
.steps > li::before {
  content: counter(step);
  position: absolute; top: 0; left: 0;
  display: grid; place-items: center; width: 1.75rem; height: 1.75rem; border-radius: 9999px;
  background: color-mix(in oklab, var(--ui-primary) 12%, transparent); color: var(--ui-primary);
  font-size: 0.875rem; font-weight: 600;
}
</style>
