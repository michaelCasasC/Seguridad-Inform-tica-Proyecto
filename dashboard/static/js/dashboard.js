const porId = id => document.getElementById(id);
const cuerpo = porId('alertas');
const conexion = porId('conexion');
const filtros = porId('filtros');
const lienzo = porId('grafico-actividad');
const tipos = { ARP_SPOOFING: 'arp', DNS_SPOOFING: 'dns' };
const formatoHora = new Intl.DateTimeFormat('es', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });
const formatoFecha = new Intl.DateTimeFormat('es', { day: '2-digit', month: '2-digit' });
let ultimaVersion;
let alertas = [];
let actividad = [];
let cargaInicial = true;
const inicioCarga = performance.now();
new ResizeObserver(dibujarActividad).observe(lienzo);

function mostrarSkeletonTabla() {
  const anchos = ['32px', '132px', '96px', '104px', '126px', '38px', '72px'];
  const filas = Array.from({ length: 4 }, () => {
    const fila = document.createElement('tr');
    fila.className = 'fila-skeleton';
    fila.setAttribute('aria-hidden', 'true');
    for (const ancho of anchos) {
      const celda = fila.insertCell();
      const barra = document.createElement('span');
      barra.className = 'skeleton skeleton-celda';
      barra.style.width = ancho;
      celda.append(barra);
    }
    return fila;
  });
  cuerpo.replaceChildren(...filas);
}

function mostrarActividad(muestra) {
  const eventos = muestra
    .map(alerta => ({ tiempo: Date.parse(alerta.timestamp), tipo: tipos[alerta.tipo] }))
    .filter(evento => Number.isFinite(evento.tiempo) && evento.tipo);
  if (!eventos.length) {
    actividad = [];
    lienzo.hidden = true;
    porId('datos-actividad').replaceChildren();
    porId('estado-actividad').textContent = 'Sin actividad registrada.';
    porId('estado-actividad').hidden = false;
    return;
  }

  const tiempos = eventos.map(evento => evento.tiempo);
  const minuto = 60_000;
  const inicio = Math.floor(Math.min(...tiempos) / minuto) * minuto;
  const intervalos = 8;
  const paso = Math.max(minuto, Math.ceil((Math.max(...tiempos) - inicio + 1) / (intervalos * minuto)) * minuto);
  actividad = Array.from({ length: intervalos }, (_, indice) => ({ tiempo: inicio + indice * paso, arp: 0, dns: 0 }));
  for (const evento of eventos) {
    const indice = Math.floor((evento.tiempo - inicio) / paso);
    actividad[indice][evento.tipo]++;
  }
  const datos = actividad.map(bloque => {
    const intervalo = document.createElement('li');
    intervalo.textContent = formatoFecha.format(bloque.tiempo) + ' ' + formatoHora.format(bloque.tiempo)
      + ' · ARP ' + bloque.arp + ' · DNS ' + bloque.dns;
    return intervalo;
  });
  porId('datos-actividad').replaceChildren(...datos);
  porId('estado-actividad').hidden = true;
  lienzo.hidden = false;
  dibujarActividad();
}

function dibujarActividad() {
  if (actividad.length === 0 || lienzo.clientWidth === 0) return;
  const ancho = lienzo.clientWidth;
  const alto = lienzo.clientHeight;
  const escala = window.devicePixelRatio || 1;
  lienzo.width = ancho * escala;
  lienzo.height = alto * escala;
  const ctx = lienzo.getContext('2d');
  ctx.scale(escala, escala);
  ctx.font = '11px "Segoe UI", sans-serif';
  const izquierda = 28;
  const arriba = 10;
  const base = alto - 22;
  const tramoX = (ancho - izquierda - 22) / (actividad.length - 1);
  const nivel = Math.max(1, Math.ceil(Math.max(...actividad.map(bloque => Math.max(bloque.arp, bloque.dns))) / 4));
  const y = valor => base - (base - arriba) * valor / (4 * nivel);
  ctx.strokeStyle = '#e5e5e1';
  ctx.fillStyle = '#5f656a';
  ctx.textAlign = 'right';
  for (let i = 0; i <= 4; i++) {
    const altura = Math.round(y(i * nivel)) + 0.5;
    ctx.beginPath();
    ctx.moveTo(izquierda, altura);
    ctx.lineTo(ancho - 10, altura);
    ctx.stroke();
    ctx.fillText(i * nivel, izquierda - 7, altura + 4);
  }
  ctx.textAlign = 'center';
  const multidia = formatoFecha.format(actividad[0].tiempo) !== formatoFecha.format(actividad.at(-1).tiempo);
  const formato = multidia ? formatoFecha : formatoHora;
  actividad.forEach((bloque, i) => {
    if (ancho >= 430 || i % 2 === 0 || i === actividad.length - 1) {
      ctx.fillText(formato.format(bloque.tiempo), izquierda + i * tramoX, alto - 5);
    }
  });
  for (const tipo of ['arp', 'dns']) {
    ctx.strokeStyle = getComputedStyle(lienzo).getPropertyValue('--' + tipo).trim();
    ctx.lineWidth = 2;
    ctx.setLineDash(tipo === 'dns' ? [5, 3] : []);
    ctx.beginPath();
    actividad.forEach((bloque, i) => {
      const x = izquierda + i * tramoX;
      if (i === 0) ctx.moveTo(x, y(bloque[tipo]));
      else ctx.lineTo(x, y(bloque[tipo]));
    });
    ctx.stroke();
  }
}

function mostrarResumen() {
  const mitigadas = alertas.filter(alerta => alerta.mitigada).length;
  porId('total').textContent = alertas.length;
  porId('alto').textContent = alertas.filter(alerta => alerta.riesgo >= 70).length;
  porId('mitigadas').textContent = mitigadas;
  porId('pendientes').textContent = alertas.length - mitigadas;
  for (const [nombre, tipo] of Object.entries(tipos)) {
    const cantidad = alertas.filter(alerta => alerta.tipo === nombre).length;
    porId('cantidad-' + tipo).textContent = cantidad;
    porId('barra-' + tipo).style.width = (alertas.length ? cantidad * 100 / alertas.length : 0) + '%';
  }
  mostrarActividad(alertas);
}

function mostrarTabla() {
  const filtro = filtros.querySelector('input:checked').value;
  const visibles = filtro ? alertas.filter(alerta => alerta.tipo === filtro) : alertas;
  const filas = visibles.map(alerta => {
    const fila = document.createElement('tr');
    const celdas = [
      [alerta.id, 'codigo'], [alerta.timestamp.replace('T', ' '), 'codigo'],
      [alerta.tipo.replace('_SPOOFING', ' spoofing'), ''],
      [alerta.ip_victima, 'codigo'], [alerta.mac_atacante, 'codigo'],
      [alerta.riesgo, alerta.riesgo >= 70 ? 'numero riesgo-alto' : 'numero'],
      alerta.mitigada ? ['Mitigada', 'estado-mitigada'] : ['Pendiente', 'estado-pendiente'],
    ];
    for (const [texto, clase] of celdas) {
      const celda = fila.insertCell();
      celda.className = clase;
      celda.textContent = texto;
    }
    return fila;
  });
  if (filas.length) cuerpo.replaceChildren(...filas);
  else mostrarMensaje(filtro ? 'No hay alertas de este tipo.' : 'Todavía no hay alertas registradas.');
}

function mostrarMensaje(texto) {
  const fila = document.createElement('tr');
  const celda = fila.insertCell();
  celda.colSpan = 7;
  celda.className = 'vacio';
  celda.textContent = texto;
  cuerpo.replaceChildren(fila);
}

function mostrarConexion(estado, texto) {
  if (conexion.dataset.estado !== estado) {
    conexion.dataset.estado = estado;
    conexion.textContent = texto;
  }
}

function finalizarSkeleton() {
  if (!cargaInicial) return;
  document.body.classList.remove('cargando');
  cargaInicial = false;
}

async function actualizar() {
  try {
    const respuesta = await fetch(document.body.dataset.alertasUrl, { cache: 'no-store' });
    if (!respuesta.ok) throw new Error('HTTP ' + respuesta.status);
    const version = await respuesta.text();
    if (cargaInicial) {
      const restante = Math.max(0, 200 - (performance.now() - inicioCarga));
      if (restante > 0) await new Promise(r => setTimeout(r, restante));
    }
    if (version !== ultimaVersion) {
      alertas = JSON.parse(version);
      finalizarSkeleton();
      mostrarResumen();
      mostrarTabla();
      ultimaVersion = version;
    } else if (cargaInicial) {
      finalizarSkeleton();
    }
    mostrarConexion('activo', 'En vivo');
  } catch {
    finalizarSkeleton();
    mostrarConexion('error', 'Sin conexión · reintentando');
    if (ultimaVersion === undefined) {
      mostrarMensaje('No se pudieron consultar las alertas.');
      porId('estado-actividad').textContent = 'Actividad no disponible.';
    }
  } finally {
    setTimeout(actualizar, 2000);
  }
}

filtros.disabled = false;
filtros.addEventListener('change', () => {
  if (ultimaVersion !== undefined) mostrarTabla();
});
mostrarConexion('conectando', 'Conectando…');
mostrarSkeletonTabla();
actualizar();
