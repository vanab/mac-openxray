(function flightViewer() {
    "use strict";
    const el = id => document.getElementById(id);
    const d = JSON.parse(el("report").textContent);
    const modes = Object.fromEntries(d.conditions.map(x => [x.id, x]));
    const maps = Object.fromEntries(d.maps.map(x => [x.id, x]));
    const fmt = (value, dec = 1) => value == null ? "—" :
        new Intl.NumberFormat("ru-RU", {maximumFractionDigits:dec, minimumFractionDigits:dec}).format(value);
    const esc = s => String(s).replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
    const fact = (k, v) => `<div><dt>${k}</dt><dd>${v}</dd></div>`;
    const warning = item => item.cpu_busy_pct >= 25;
    const link = (path, text) => `<a href="${esc(path)}" download>${esc(text)}</a>`;
    const typeName = map => esc(map.id);
    const profile = d.profile;
    const setup = {far:"максимальная",extended:"увеличенная",standard:"стандартная"}[profile.distance];
    const size = v => v.join(" × ");
    const overall = d.summary;
    const production = new Date(Math.min(...d.maps.map(m => m.origin)));
    const precision = new Intl.DateTimeFormat("ru-RU", {day:"numeric",month:"long",year:"numeric"});
    const base = (map, filename) => `runs/${map.id}/${filename}`;
    const slowest = d.maps.flatMap(m => m.shots.map(s => ({m,s}))).sort((a,b) => a.s.stats.fps - b.s.stats.fps)[0];
    const caption = (m,s) => m.routes.find(r => r.id === s.route);
    el("platform").textContent = `${d.host.chip}  /  macOS ${d.host.macOS}  /  ${precision.format(production)}`;
    el("setup").textContent = `Extreme · дальность ${setup} · ${size(profile.render)} (${profile.scale}%) → ${size(profile.surface)} · ${profile.uncapped?"без лимита":"лимит 60 FPS"}`;
    el("facts").innerHTML = fact("Карты", d.maps.length === d.planned ? d.maps.length : `${d.maps.length}/${d.planned}`) +
        fact("Пролёты", fmt(overall.flights,0)) + fact("Кадры", fmt(overall.frames,0)) + fact("Средний FPS", fmt(overall.fps)) +
        fact("Близко к цели", `${overall.target} из ${overall.cases}`);
    const {m:worstMap, s:worstShot} = slowest;
    if (worstShot.image) {
        el("slowest").innerHTML = `<img alt="" src="${esc(base(worstMap, worstShot.image))}"><span>Минимум FPS в основной серии · <strong>${fmt(worstShot.stats.fps)} FPS</strong><b>${esc(worstMap.title)} · ${esc(modes[worstShot.weather].title)}</b>${esc(caption(worstMap,worstShot).name)}</span>`;
        el("slowest").onclick = () => openShot(worstMap.id, worstShot.weather, worstShot.route);
    } else el("slowest").hidden = true;
    const first = d.maps[0].shots[0];
    el("method-profile").textContent =
        `OpenXRay arm64, OpenGL 4.1. Профиль Extreme, карты теней ${{far:4096,extended:3072,standard:2048}[profile.distance]}, тени травы включены. Лучи выставлены на высокое качество и зависят от погоды. Один пролёт длится ${fmt(first.seconds)} с. Загрузка и прогрев исключены из расчёта.`;
    el("selection").textContent = "Участки отобраны после коротких пролётов утром без лимита FPS. Учитывались медиана времени кадра, число треугольников и вызовов отрисовки, а также разнообразие видимых мест. Счётчики геометрии включают повторные проходы отрисовки.";
    el("survey").hidden = !d.survey;
    el("diagnostics").hidden = !d.diagnostics;
    el("presentation").hidden = !d.presentation;
    el("fingerprint").textContent = `SHA-256 движка · ${d.identity.engine_sha256}`;
    const common = d.conditions.filter(w => !w.only);
    const specials = d.conditions.filter(w => w.only);
    const columns = [...common, ...(specials.length > 1 ? [{id:"special", title:"Особая", time:"по карте"}] : specials)];
    const which = (m, w) => w.id === "special" ? specials.find(x => m.cells[x.id]) : w;
    const metrics = {
        fps:      {size:[40,50,55,59.5], unit:"FPS", high:true},
        low1:     {size:[25,35,45,55], unit:"FPS", high:true},
        p95:      {size:[17,20,25,33.34], unit:"мс"},
        p99:      {size:[18,20,25,33.34], unit:"мс"},
        max:      {size:[20,33.34,50,100], unit:"мс"},
        slow_pct: {size:[1,5,10,25], unit:"%"},
        cpu:      {size:[40,60,75,90], unit:"%"},
        polys:    {size:[250,500,800,1200], unit:"тыс."}
    };
    const value = (o, k) => k === "polys" ? o[k]/1000 : o[k];
    let group = "all";
    const table = el("heat");
    table.style.minWidth = Math.max(360, 203 + columns.length*86) + "px";
    table.tHead.innerHTML = `<tr><th scope="col">Локация</th>${columns.map(c =>
        `<th scope="col">${esc(c.title)}<span>${esc(c.time)}</span></th>`).join("")}</tr>`;
    const makeLegend = (metric, cuts) => {
        const a = [0,1,2,3,4].map((i) => {
            const bounds = i === 0 ? `< ${cuts[0]}` : i === 4 ? `≥ ${cuts[3]}` : `${cuts[i-1]}–${cuts[i]}`;
            return `<span class="t${metric.high?i:4-i}"><i></i>${esc(bounds.replaceAll(".",","))}</span>`;
        });
        return a.join("");
    };
    function render() {
        const k = el("metric").value, metric = metrics[k];
        const sort = el("sort").value;
        const q = el("search").value.trim().toLowerCase().replaceAll("ё","е");
        const matches = m => group === "all" || Object.values(m.cells).some(c => group === "busy" ? warning(c) : c.fps < 55);
        const list = d.maps.filter(m => matches(m)
            && `${m.title} ${m.id}`.toLowerCase().replaceAll("ё","е").includes(q));
        const cuts = metric.size;
        el("legend").innerHTML = makeLegend(metric, cuts);
        const priority = map => {
            const a = Object.values(map.cells).map(c => value(c,k)).filter(x => x != null);
            if(!a.length) return -Infinity;
            return metric.high ? -Math.min(...a) : Math.max(...a);
        };
        if (sort === "worst") list.sort((a,b) => priority(b) - priority(a));
        if (sort === "name") list.sort((a,b) => a.title.localeCompare(b.title,"ru"));
        const cell = (m,col) => {
            const w = which(m,col), entry = w && m.cells[w.id];
            if (!entry) return `<td class="empty" title="У карты нет такого сценария">—</td>`;
            const v = value(entry,k);
            const n = cuts.filter(x => v >= x).length;
            const className = v == null ? "" : "t"+(metric.high?n:4-n);
            const label = fmt(v, k==="polys"||k==="cpu" ? 0:1);
            const info = `${m.title} · ${w.title} · ${w.time} · ${label} ${metric.unit}\n${fmt(entry.fps,2)} FPS · p99 ${fmt(entry.p99)} мс · CPU ${fmt(entry.cpu,0)}%${warning(entry)?" · высокая загрузка":""}`;
            return `<td><button class="${className}" title="${esc(info)}" aria-label="${esc(info)}" data-map="${esc(m.id)}" data-mode="${esc(w.id)}">${label}${warning(entry)?"<sup>†</sup>":""}</button></td>`;
        };
        table.tBodies[0].innerHTML = list.map(m => `<tr><th scope="row">${esc(m.title)}<small>${typeName(m)}${m.closed?" · в помещении":""}</small></th>${columns.map(w => cell(m,w)).join("")}</tr>`).join("") ||
            `<tr><td colspan="${columns.length+1}">Нет совпадений. Измените запрос или фильтр.</td></tr>`;
        const note = specials.length>1 ? " Особая погода — шторм ЧАЭС или профиль помещений." : "";
        el("explain").textContent = `Карт в таблице — ${list.length}. Выберите число, чтобы посмотреть пролёты. † — высокая загрузка CPU.${note} Порог «близко к цели» — от 59,5 FPS при p99 до 20 мс.`;
        compare(list);
    }
    function compare(list) {
        const items = d.conditions.map(w => {
            const rows = list.map(m => m.cells[w.id]).filter(Boolean);
            const sum = key => rows.reduce((count,o) => count+o[key],0);
            return {w, n:rows.length, fps:sum("frames")/sum("seconds"), pass:sum("target")};
        }).filter(x => x.n > 0);
        items.sort((a,b) => Number(!!a.w.only) - Number(!!b.w.only) || a.fps-b.fps);
        const limit = Math.max(60,...items.map(s => s.fps));
        el("weather-note").textContent = items.length ?
            "Сумма кадров, делённая на суммарное время. Специальные условия отмечены звёздочкой. Они проверялись только на отдельных картах." :
            "Нет подходящих карт.";
        el("comparison").innerHTML = items.length ? `<div class="climate-row head"><span>Условия</span><span></span><span>FPS</span><span>У цели</span></div>` +
            items.map(item => `<div class="climate-row"><span>${esc(item.w.title)}${item.w.only?" *":""}</span><div class="weatherbar"><i style="width:${item.fps/limit*100}%"></i></div><span>${fmt(item.fps,2)}</span><span>${item.pass} из ${item.n}</span></div>`).join("") : "";
    }
    document.querySelectorAll(".tabs button").forEach(btn => btn.onclick = () => {
        group = btn.dataset.group;
        document.querySelectorAll(".tabs button").forEach(x => x.setAttribute("aria-pressed", String(x===btn)));
        render();
    });
    el("search").oninput = el("metric").onchange = el("sort").onchange = render;
    table.addEventListener("click", e => {
        const cell = e.target.closest("button[data-map]");
        if (cell) openShot(cell.dataset.map,cell.dataset.mode);
    });
    const dlg = el("detail");
    el("close").onclick = () => dlg.close();
    dlg.addEventListener("click",e => {
        const r = dlg.getBoundingClientRect();
        if(e.target===dlg && (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)) dlg.close();
    });
    const option = (v,t) => `<option value="${esc(v)}">${esc(t)}</option>`;
    el("pick-map").innerHTML = d.maps.map(m => option(m.id, `${m.title}`)).join("");
    el("pick-map").onchange = () => openShot(el("pick-map").value, el("pick-mode").value);
    el("pick-mode").onchange = () => openShot(el("pick-map").value, el("pick-mode").value, current?.s.route);
    let current;
    function openShot(lv, key, route) {
        el("film").pause();
        const map = maps[lv];
        if (!map) return;
        if(!map.cells[key]) key = Object.keys(map.cells)[0];
        const weather = modes[key], cell = map.cells[key];
        const shots = map.shots.filter(s => s.weather === key);
        el("detail-id").textContent = "Кампания / " + map.id;
        el("detail-name").textContent = map.title;
        el("pick-map").value = lv;
        el("pick-mode").innerHTML = d.conditions.filter(w => map.cells[w.id]).map(w => option(w.id,w.title+" · "+w.time)).join("");
        el("pick-mode").value = key;
        el("detail-sample").textContent = `${fmt(cell.frames,0)} кадров · ${fmt(cell.seconds)} с`;
        el("detail-caption").textContent = weather.info + (map.closed && key !== "inside" ? " Тест под крышей, внешняя погода может быть незаметна." : "") +
            (warning(cell) ? " † Зафиксирована высокая общая загрузка CPU." : "");
        el("detail-values").innerHTML = fact("Средний FPS", fmt(cell.fps,2)) + fact("1% low", fmt(cell.low1)) +
            fact("p95, мс",fmt(cell.p95)) + fact("p99, мс",fmt(cell.p99)) + fact("Дольше 20 мс",fmt(cell.slow_pct)+"%") +
            fact("Пик, мс",fmt(cell.max)) + fact("CPU",cell.cpu==null ? "—" : fmt(cell.cpu,0)+"%");
        el("routes").innerHTML = shots.map(s => {
            const shot = caption(map,s);
            return `<button data-route="${s.route}" type="button">${s.image?`<img src="${esc(base(map,s.image))}" alt="">`:""}<b>${s.route} · ${esc(shot.name)}</b><span>${fmt(s.stats.fps)} FPS · p99 ${fmt(s.stats.p99)} мс</span></button>`;
        }).join("");
        el("routes").querySelectorAll("button").forEach(btn => btn.onclick=()=>details(map,shots.find(s=>s.route===btn.dataset.route)));
        if(!dlg.open) dlg.showModal();
        dlg.scrollTop=0;
        const chosen = shots.find(x => x.route===route) || shots.slice().sort((a,b)=>a.stats.fps-b.stats.fps)[0];
        details(map, chosen);
        const selected = el("routes").querySelector('[aria-pressed="true"]');
        el("routes").scrollLeft = selected.offsetLeft - el("routes").offsetLeft;
    }
    function details(m,s) {
        current = {m,s};
        const meta = caption(m,s), a=s.stats;
        el("routes").querySelectorAll("button").forEach(b=>b.setAttribute("aria-pressed",String(b.dataset.route===s.route)));
        el("shot-name").textContent = s.route+" · "+meta.name;
        el("timescale").textContent = `${fmt(a.frames,0)} кадров · ${fmt(a.seconds)} с`;
        el("length").textContent = fmt(meta.length)+" м";
        const coords = p => `(${p.map(x => fmt(x,0)).join(", ")})`;
        el("coords").textContent = coords(meta.rail[0]) + " → " + coords(meta.rail[2]);
        el("from-detail").hidden = !m.shots.some(item=>item.route===s.route && item.movie);
        el("peak").textContent = s.peak ? `Самый долгий кадр — ${fmt(s.peak.frame)} мс на отметке ${fmt(s.peak.progress*s.seconds,2)} с. Позиция ${coords([s.peak.x,s.peak.y,s.peak.z])}.` : "";
        el("shot-stats").textContent = `${fmt(a.fps,2)} FPS · 1% low ${fmt(a.low1)} · пиковый кадр ${fmt(a.max)} мс · дольше 20 мс ${a.slow} из ${a.frames} · CPU ${a.cpu == null ? "—" : fmt(a.cpu,0)+"%"} · ${fmt(a.polys,0)} треугольников и ${fmt(a.draws,0)} вызовов на кадр`;
        const effects = [`Дальность ${fmt(a.far,0)} м`, `проход объёмных лучей в ${fmt(a.rays_pct,0)}% кадров`,
            `дождь ${fmt(a.rain*100,0)}%`, `мокрые поверхности в ${fmt(a.wet_pct,0)}% кадров`, `кадров со вспышкой ${a.lightning}`];
        el("shot-effects").textContent=effects.join(" · ");
        const timing=s.stages;
        el("stages").hidden=!timing;
        if(timing) {
            el("stage-times").textContent=
                `Медиана обновления — ${fmt(timing.update_median,2)} мс, отрисовки — ${fmt(timing.render_median,2)} мс. `+
                `В самом долгом кадре обновление заняло ${fmt(s.peak.update,2)} мс, отрисовка — ${fmt(s.peak.render,2)} мс.`;
            el("stage-slow").textContent=(a.slow ?
                `В ${fmt(timing.render_over20,0)} из ${fmt(a.slow,0)} кадров дольше 20 мс отрисовка сама по себе заняла больше 20 мс. ` :
                "Кадров дольше 20 мс не было. ")+
                "В этот этап входят команды рендеринга, ожидание драйвера и параллельных задач. Изолированное время работы GPU здесь не измерялось.";
        }
        const cmp = (d.rechecks||[]).find(e=>e.map===m.id && e.route===s.route && e.weather===s.weather);
        el("again").hidden = !cmp;
        if (cmp) {
            const cpu = cmp.repeat_cpu == null ? "нет данных" : fmt(cmp.repeat_cpu,0)+"%";
            el("again").innerHTML = `Повтор этого участка · ${fmt(cmp.repeat_fps,2)} FPS · p99 ${fmt(cmp.repeat_p99)} мс · CPU ${cpu} · `+
                link(`repeat/${m.id}/frames.csv`,"Кадры повтора, shot "+cmp.repeat_shot)+" · "+
                link(`repeat/${m.id}/load.csv`,"Нагрузка CPU");
        }
        el("detail-files").innerHTML = link(base(m,"frames.csv"),"Кадры CSV · shot "+s.index) +
            link(base(m,"load.csv"),"Нагрузка CPU") + link(base(m,"engine.log"),"Журнал") + link(base(m,"flight.txt"),"План") +
            (s.image ? link(base(m,s.image),"Снимок JPEG"):"");
        draw();
    }
    function draw() {
        if(!dlg.open || !current) return;
        const {m,s} = current;
        const graph = el("plot"), route = el("path");
        const width = Math.max(230,graph.clientWidth), height=162;
        graph.setAttribute("viewBox",`0 0 ${width} ${height}`);
        const data=s.trace;
        const limit = Math.ceil(Math.max(30,...data.filter(Boolean).map(b=>b[1]))/10)*10;
        const pos = i => 46+i*(width-67)/(data.length-1);
        const y = ms => 136-116*ms/limit;
        const svgText = (x,y,text,anchor="start") => `<text x="${x}" y="${y}" text-anchor="${anchor}">${esc(text)}</text>`;
        const line=(x1,y1,x2,y2,stroke,attr="")=>`<line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${stroke}" ${attr}/>`;
        let chart="";
        for (const ms of [0,limit/2,limit]) {
            chart += line(45,y(ms),width-18,y(ms),"#2f3c36") + svgText(39,y(ms)+4,fmt(ms,0),"end");
        }
        chart += svgText(7,12,"мс")+svgText(pos(0),154,"0 с")+svgText(pos(data.length-1),154,fmt(s.seconds)+" с","end");
        chart += line(45,y(1000/60),width-18,y(1000/60),"#f1d197",'stroke-dasharray="4 4"');
        const points = [];
        data.forEach((p,i)=>{
            if (!p) return;
            const x=pos(i);
            const title=`${fmt(i*s.seconds/data.length,2)} с · медиана ${fmt(p[0],2)} мс · пик ${fmt(p[1],2)} мс`;
            chart+=`<g><title>${title}</title>${line(x,y(p[0]),x,y(p[1]),"#f6ab8f",'stroke-width="2"')}<circle cx="${x}" cy="${y(p[1])}" r="1.6" fill="#f6ab8f"/></g>`;
            points.push(`${x},${y(p[0])}`);
        });
        if (s.peak) {
            const px=pos(s.peak.progress*(data.length-1)), py=y(s.peak.frame);
            chart+=line(px,py,px,136,"#ffaf93",'stroke-dasharray="2 4"')+
                `<circle cx="${px}" cy="${py}" r="4" fill="#141818" stroke="#ffaf93" stroke-width="2"/>`;
        }
        graph.innerHTML=chart+`<polyline fill="none" stroke="#98dcc5" stroke-width="2.2" points="${points.join(" ")}"/>`;
        const w=Math.max(220,route.clientWidth);
        route.setAttribute("viewBox",`0 0 ${w} ${height}`);
        const [from,ctrl,to] = caption(m,s).rail;
        const xs=[from[0],ctrl[0],to[0]], zs=[from[2],ctrl[2],to[2]];
        const range=v=>Math.max(...v)-Math.min(...v);
        const scale=Math.min((w-64)/Math.max(.1,range(xs)),(height-48)/Math.max(.1,range(zs)));
        const xy=p=>[w/2+(p[0]-Math.min(...xs)-range(xs)/2)*scale,height/2-(p[2]-Math.min(...zs)-range(zs)/2)*scale];
        const [a,b,c]=[from,ctrl,to].map(xy);
        let layout="";
        for(let i=0;i<w;i+=24)layout+=line(i,0,i,height,"#1e2a25");
        for(let i=0;i<height;i+=24)layout+=line(0,i,w,i,"#1e2a25");
        layout+=`<path d="M${a} Q${b} ${c}" stroke="#f1d197" stroke-width="2.6" fill="none"/>`;
        layout+=`<circle cx="${a[0]}" cy="${a[1]}" r="4" fill="#98dcc5"/><circle cx="${c[0]}" cy="${c[1]}" r="4" fill="#fbab8c"/>`;
        if (s.peak) {
            const [x,y]=xy([s.peak.x,s.peak.y,s.peak.z]);
            layout+=`<circle cx="${x}" cy="${y}" r="7" stroke="#ffaf93" stroke-width="2" fill="none"/>`;
        }
        route.innerHTML=layout+svgText(a[0],a[1]-9,"0 с","middle")+svgText(c[0],c[1]+16,fmt(s.seconds,0)+" с","middle")+svgText(9,18,"+Z ↑")+svgText(w-8,18,"+X →","end");
    }
    function films() {
        const clips = d.maps.filter(m=>m.shots.some(s => s.movie));
        el("movies").hidden = el("movie-link").hidden = !clips.length;
        if (!clips.length) return;
        el("movie-map").innerHTML=clips.map(m=>option(m.id,m.title)).join("");
        const film=el("film");
        function chooseFilm(map,route) {
            const entries=map.shots.filter(s=>s.movie).sort((a,b)=>a.route.localeCompare(b.route));
            const s=entries.find(x=>x.route===route)||entries[0];
            const w=modes[s.weather];
            el("movie-map").value=map.id;
            el("playlist").innerHTML=entries.map(x =>
                `<button type="button" data-track="${x.route}" aria-pressed="${s===x}"><img width="95" height="62" loading="lazy" src="${esc(base(map,x.image))}" alt=""><span><b>${x.route} · ${esc(caption(map,x).name)}</b><small>${esc(modes[x.weather].title)} · ${modes[x.weather].time} · ${fmt(x.seconds,0)} с</small></span></button>`
            ).join("");
            for (const btn of el("playlist").querySelectorAll("button")) btn.onclick=()=>chooseFilm(map,btn.dataset.track);
            film.pause();
            film.poster=base(map,s.image);
            film.src=s.movie;
            film.load();
            el("film-label").textContent=`${map.title} · ${s.route} · ${w.title}, ${w.time} · отдельная запись`;
            el("download").href=s.movie;
            el("movie-details").onclick=()=>{film.pause();openShot(map.id,s.weather,s.route)};
        }
        el("movie-map").onchange=()=>chooseFilm(maps[el("movie-map").value]);
        el("from-detail").onclick=()=>{
            if(!current)return;
            dlg.close();
            chooseFilm(current.m,current.s.route);
            el("movies").scrollIntoView({block:"start"});
        };
        chooseFilm(clips[0]);
    }
    function repeats(){
        const rows=d.rechecks||[];
        if(!rows.length) return;
        el("rerun").hidden=el("rerun-link").hidden=false;
        el("rerun-info").textContent="Повторно проверены участки, где средняя загрузка CPU достигла 75%, хотя бы четверть выборок показала от 90% или не хватило данных CPU. Маршрут, погода и графика те же. В основной таблице сохранены первые результаты.";
        const pair=(a,b,n)=>fmt(a,n)+" → "+fmt(b,n);
        const select=el("rerun-map"), table=el("rerun-table");
        const ids=[...new Set(rows.map(r=>r.map))];
        select.innerHTML=option("", "Все карты")+ids.map(id=>option(id,maps[id].title)).join("");
        function show() {
            const subset=rows.filter(r=>!select.value || select.value===r.map);
            const sum=key=>subset.reduce((a,b)=>a+b[key],0);
            const fps=tag=>sum(tag+"_frames")/sum(tag+"_seconds");
            const warningCount=subset.filter(r=>r.repeat_note).length;
            el("rerun-summary").textContent=`Пролётов — ${subset.length} · средний FPS на этих участках ${pair(fps("before"),fps("repeat"),1)}`+
                (warningCount ? ` · с пометкой † — ${warningCount}`:"");
            table.tBodies[0].innerHTML=subset.map(r=>{
                const m=maps[r.map], w=modes[r.weather], info=m.routes.find(a=>a.id===r.route);
                return `<tr><th scope="row"><button data-lv="${esc(m.id)}" data-id="${esc(w.id)}" data-shot="${esc(r.route)}">${esc(m.title)} · ${esc(r.route)}${r.repeat_note?" †":""}<small>${esc(info.name)}</small></button></th><td>${esc(w.title)}</td><td>${pair(r.before_cpu,r.repeat_cpu,0)}</td><td>${pair(r.before_fps,r.repeat_fps,1)}</td><td>${pair(r.before_p99,r.repeat_p99,1)}</td></tr>`;
            }).join("");
            table.parentElement.scrollTop=0;
        }
        select.onchange=show;
        show();
        el("rerun-table").addEventListener("click",event=>{
            const btn=event.target.closest("[data-lv]");
            if(btn)openShot(btn.dataset.lv,btn.dataset.id,btn.dataset.shot);
        });
    }
    repeats();
    films();
    window.addEventListener("resize",draw);
    render();
})();
