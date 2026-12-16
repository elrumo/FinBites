import { extendLocale } from '@nuxt/ui/composables'
import { ca } from '@nuxt/ui/locale'

// Nuxt UI has no Occitan: its own strings (close buttons, empty lists, pickers…) in Aranese, over the Catalan ones.
export default extendLocale(ca, {
  name: 'Occitan',
  code: 'oc',
  messages: {
    alert: {
      close: 'Barrar'
    },
    authForm: {
      hidePassword: 'Amagar era contrasenha',
      showPassword: 'Amuishar era contrasenha',
      submit: 'Contunhar'
    },
    banner: {
      close: 'Barrar'
    },
    breadcrumb: {
      label: 'camin de navegacion'
    },
    calendar: {
      label: 'Data der eveniment',
      monthPicker: 'Selector de mes',
      nextMonth: 'Mes següent',
      nextYear: 'An següent',
      prevMonth: 'Mes anterior',
      prevYear: 'An anterior',
      yearPicker: 'Selector d’an'
    },
    carousel: {
      dots: 'Causir era diapositiva que s’amuishe',
      goto: 'Anar ara diapositiva {slide}',
      next: 'Següent',
      prev: 'Anterior',
      roledescription: 'carrossèl',
      slide: 'diapositiva'
    },
    chatAttachment: {
      uploading: 'Cargant',
      error: 'Non s’a pogut cargar'
    },
    chatMessages: {
      autoScroll: 'Desplaçar entà baish'
    },
    chatPrompt: {
      placeholder: 'Escriu eth tòn messatge aciu…',
      queue: 'Messatges ena coa',
      sendNow: 'Mandar ara',
      edit: 'Editar',
      remove: 'Suprimir'
    },
    chatPromptSubmit: {
      label: 'Mandar',
      reload: 'Tornar a ensajar',
      stop: 'Arturar era generacion'
    },
    chatReasoning: {
      thinking: 'Pensant…',
      thought: 'A pensat',
      thoughtFor: 'A pensat pendent {duration}'
    },
    colorMode: {
      dark: 'Escur',
      light: 'Clar',
      switchToDark: 'Cambiar ath mòde escur',
      switchToLight: 'Cambiar ath mòde clar',
      system: 'Sistèma'
    },
    commandPalette: {
      back: 'Tornar',
      close: 'Barrar',
      noData: 'Sense donades',
      noMatch: 'Non i a donades coincidentes',
      placeholder: 'Escriu ua comanda o cèrca…',
      results: 'Resultats'
    },
    contentSearch: {
      links: 'Ligams',
      search: 'Resultats',
      theme: 'Tèma'
    },
    contentSearchButton: {
      label: 'Cercar…'
    },
    contentToc: {
      title: 'En aguesta pagina'
    },
    dropdownMenu: {
      noMatch: 'Non i a donades coincidentes',
      search: 'Cercar…'
    },
    dashboardSearch: {
      theme: 'Tèma'
    },
    dashboardSearchButton: {
      label: 'Cercar…'
    },
    dashboardSidebarCollapse: {
      collapse: 'Plegar era barra laterau',
      expand: 'Desplegar era barra laterau'
    },
    dashboardSidebarToggle: {
      close: 'Barrar era barra laterau',
      open: 'Daurir era barra laterau'
    },
    drawer: {
      close: 'Barrar'
    },
    editorEmojiMenu: {
      label: 'Emojis'
    },
    editorMentionMenu: {
      label: 'Mencions'
    },
    editorSuggestionMenu: {
      label: 'Suggestions'
    },
    error: {
      clear: 'Tornar ara pagina principau'
    },
    fileUpload: {
      removeFile: 'Suprimir {filename}'
    },
    header: {
      close: 'Barrar eth menú',
      open: 'Daurir eth menú'
    },
    inputDate: {
      day: 'dia',
      dayPeriod: 'AM/PM',
      era: 'èra',
      hour: 'ora',
      minute: 'minuta',
      month: 'mes',
      second: 'segonda',
      timeZoneName: 'zòna orària',
      year: 'an'
    },
    inputMenu: {
      create: 'Crear «{label}»',
      noData: 'Sense donades',
      noMatch: 'Non i a donades coincidentes',
      trigger: 'Amuishar es opcions'
    },
    inputNumber: {
      decrement: 'Redusir',
      increment: 'Aumentar',
      roledescription: 'camp numeric'
    },
    inputRating: {
      rate: 'Valorar {value} de {length}'
    },
    inputTime: {
      dayPeriod: 'AM/PM',
      hour: 'ora',
      minute: 'minuta',
      second: 'segonda',
      timeZoneName: 'zòna orària'
    },
    listbox: {
      noData: 'Sense donades',
      noMatch: 'Non i a donades coincidentes',
      search: 'Cercar…'
    },
    modal: {
      close: 'Barrar'
    },
    pagination: {
      first: 'Prumèra pagina',
      last: 'Darrèra pagina',
      next: 'Pagina següenta',
      page: 'Pagina {page}',
      prev: 'Pagina anteriora'
    },
    pinInput: {
      input: 'còdi PIN, caractèr {index} de {length}'
    },
    pricingTable: {
      caption: 'Comparacion de plans de prètz'
    },
    prose: {
      codeCollapse: {
        closeText: 'Replegar',
        label: '{text} {name}',
        name: 'còdi',
        openText: 'Desplegar'
      },
      collapsible: {
        closeText: 'Amagar',
        label: '{text} {name}',
        name: 'proprietats',
        openText: 'Amuishar'
      },
      pre: {
        copy: 'Copiar eth còdi en pòrtapapèrs'
      },
      prompt: {
        copy: 'Copiar era instruccion',
        openIn: 'Daurir en {name}'
      }
    },
    sidebar: {
      close: 'Barrar',
      toggle: 'Alternar'
    },
    selectMenu: {
      create: 'Crear «{label}»',
      noData: 'Sense donades',
      noMatch: 'Non i a donades coincidentes',
      search: 'Cercar…'
    },
    skeleton: {
      label: 'cargant'
    },
    slideover: {
      close: 'Barrar'
    },
    slider: {
      max: 'Maxim',
      min: 'Minim',
      thumb: 'Cursor',
      value: 'Valor {index} de {total}'
    },
    stepper: {
      label: 'progrès'
    },
    table: {
      noData: 'Sense donades'
    },
    toast: {
      close: 'Barrar'
    },
    toaster: {
      label: 'Notificacion',
      viewport: 'Notificacions ({hotkey})'
    }
  }
})
