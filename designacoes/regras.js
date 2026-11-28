// Regras do módulo Designações (sem tela): funções, datas das reuniões, tempo sem fazer, conflitos e sugestões.
(function(raiz){
  const FUNCOES={
    presidente:{nome:'Presidente',icone:'user-round'},
    oracao:{nome:'Oração inicial',curto:'Oração',icone:'hand-heart'},
    leitor:{nome:'Leitor de A Sentinela',curto:'Leitor',icone:'book-open'},
    indicadores:{nome:'Indicadores',icone:'door-open'},
    zoom:{nome:'Indicador do Zoom',curto:'Zoom',icone:'video'},
    microfones:{nome:'Microfones',icone:'mic'},
    audio_video:{nome:'Áudio e vídeo',icone:'monitor-speaker'}
  };
  const FUNCOES_POR_TIPO={
    meio:['indicadores','zoom','microfones','audio_video'],
    fim:['presidente','oracao','leitor','indicadores','zoom','microfones','audio_video']
  };
  const TIPOS={meio:'Meio de semana',fim:'Fim de semana'};
  const QTD_PADRAO={
    meio:{indicadores:2,zoom:1,microfones:2,audio_video:1},
    fim:{presidente:1,oracao:1,leitor:1,indicadores:2,zoom:1,microfones:2,audio_video:1}
  };
  // Nome de cada vaga (como no quadro de anúncios): Indicadores → Auditório/Entrada, etc.
  const ROTULOS_VAGAS={indicadores:['Auditório','Entrada'],microfones:['Microfone 1','Microfone 2'],audio_video:['Áudio','Vídeo']};
  function rotuloVaga(funcao,i,total){
    if(total<=1)return FUNCOES[funcao].nome;
    return ROTULOS_VAGAS[funcao]?.[i]||((FUNCOES[funcao].curto||FUNCOES[funcao].nome)+' '+(i+1));
  }
  const GRUPOS={anciao:'Anciãos',servo:'Servos ministeriais',publicador:'Publicadores','':'Sem grupo definido'};
  const DIAS=['Domingo','Segunda','Terça','Quarta','Quinta','Sexta','Sábado'];

  const iso=d=>d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0');
  const normalizar=v=>String(v||'').normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().replace(/\s+/g,' ').trim();
  const diasEntre=(de,ate)=>Math.round((new Date(ate+'T12:00:00')-new Date(de+'T12:00:00'))/864e5);

  function quantidades(cfg){
    const q=cfg?.quantidades||{};
    const r={};
    Object.keys(QTD_PADRAO).forEach(t=>{r[t]={};FUNCOES_POR_TIPO[t].forEach(f=>{const v=Number(q[t]?.[f]);r[t][f]=Number.isInteger(v)&&v>=0&&v<=6?v:QTD_PADRAO[t][f];});});
    return r;
  }

  // Dia do fim de semana: usa a configuração do Oradores quando existe (inclusive a regra de 2027).
  function diaFimDoAno(ano,cfg){
    const o=cfg?.oradores;
    if(o){if(ano===2027&&(o.dia2027===0||o.dia2027===6))return o.dia2027;if(o.dia===0||o.dia===6)return o.dia;}
    if(ano===2027&&(cfg?.diaFim2027===0||cfg?.diaFim2027===6))return cfg.diaFim2027;
    return cfg?.diaFim===0?0:6;
  }
  // Dia do meio de semana: em 2027 pode ser outro (diaMeio2027). null = ainda não definido.
  const diaMeioValido=d=>Number.isInteger(d)&&d>=1&&d<=5;
  function diaMeioDoAno(ano,cfg){
    if(cfg?.diaMeio==null)return null;
    if(ano===2027&&diaMeioValido(cfg.diaMeio2027))return cfg.diaMeio2027;
    return Number(cfg.diaMeio);
  }
  // Os campos "em 2027" só fazem sentido antes de 2027; depois disso o dia de 2027 vira o padrão.
  const PERGUNTA_2027_ATE=2026;
  const mostrarPergunta2027=(ano=new Date().getFullYear())=>ano<=PERGUNTA_2027_ATE;

  // Reuniões de um mês: datas pelos dias configurados + reuniões salvas em outros dias (remarcadas).
  function reunioesDoMes(ano,mes,cfg,salvas=[]){
    const lista=new Map();
    const ultimo=new Date(ano,mes,0).getDate();
    const meio=diaMeioDoAno(ano,cfg);
    for(let d=1;d<=ultimo;d++){
      const dt=new Date(ano,mes-1,d),dia=dt.getDay();
      if(meio!=null&&dia===meio)lista.set(iso(dt),{data:iso(dt),tipo:'meio'});
      if(dia===diaFimDoAno(ano,cfg))lista.set(iso(dt),{data:iso(dt),tipo:'fim'});
    }
    const prefixo=ano+'-'+String(mes).padStart(2,'0');
    salvas.filter(r=>r.data?.startsWith(prefixo)).forEach(r=>lista.set(r.data,{...lista.get(r.data),...r}));
    return [...lista.values()].sort((a,b)=>a.data.localeCompare(b.data));
  }

  // A outra reunião da mesma semana (meio ↔ fim). Usada no Indicador do Zoom semanal.
  function parSemanal(data,tipo,cfg){
    if(cfg?.diaMeio==null)return null;
    const base=new Date(data+'T12:00:00');
    for(let k=1;k<=6;k++){
      const d=new Date(base);d.setDate(base.getDate()+(tipo==='meio'?k:-k));
      const alvo=tipo==='meio'?diaFimDoAno(d.getFullYear(),cfg):diaMeioDoAno(d.getFullYear(),cfg);
      if(d.getDay()===alvo)return iso(d);
    }
    return null;
  }
  const zoomSemanal=cfg=>cfg?.zoomSemanal!==false;
  const indicadoresSemanais=cfg=>cfg?.indicadoresSemanais===true;
  // Segunda-feira da semana (para agrupar o Zoom no quadro).
  function segundaDaSemana(data){const d=new Date(data+'T12:00:00');d.setDate(d.getDate()-((d.getDay()+6)%7));return iso(d);}

  const pessoasDe=(reuniao,funcao)=>(reuniao?.pessoas?.[funcao]||[]).filter(Boolean);
  const valida=r=>r&&r.data&&!r.semReuniao;

  // Última data (antes de "antesDe") em que a pessoa fez a função.
  function ultimaVez(reunioes,pessoaId,funcao,antesDe){
    let ultima=null;
    reunioes.forEach(r=>{if(valida(r)&&r.data<antesDe&&pessoasDe(r,funcao).includes(pessoaId)&&(!ultima||r.data>ultima))ultima=r.data;});
    return ultima;
  }
  function tempoSem(ultima,ref){
    if(!ultima)return 'nunca fez';
    const d=diasEntre(ultima,ref);
    if(d<7)return 'há '+d+(d===1?' dia':' dias');
    const s=Math.floor(d/7);
    if(s<9)return 'há '+s+(s===1?' semana':' semanas');
    const m=Math.floor(d/30.4);
    return 'há '+m+(m===1?' mês':' meses');
  }

  // Discurso fora numa data (pelo nome, como no módulo Oradores).
  function discursoFora(nomePessoa,data,oradores={}){
    const nome=normalizar(nomePessoa);if(!nome)return null;
    for(const d of oradores.discursantes||[]){
      if(normalizar(d.nome)!==nome)continue;
      const saidas=[...(Array.isArray(d.saidas)?d.saidas:[]),...(d.proxSaida?[{data:d.proxSaida,destino:d.destino}]:[])];
      const s=saidas.find(x=>x&&x.data===data);if(s)return s;
    }
    return null;
  }
  // Dirigente de A Sentinela é fixo (Configurações). Com discurso fora, entra o substituto fixo.
  function dirigenteSentinela(data,cfg,pessoas=[],oradores={}){
    const id=cfg?.dirigenteSentinela,sub=cfg?.dirigenteSentinelaSubstituto;if(!id)return null;
    const p=pessoas.find(x=>x.id===id);
    if(p&&discursoFora(p.nome,data,oradores)&&sub)return {id:sub,substituindo:true,titular:id};
    return {id,substituindo:false,titular:id};
  }

  // Avisos para uma pessoa em uma função de uma reunião. "oradores" = {programa, discursantes} do módulo Oradores.
  function conflitos({reuniao,pessoa,funcao,reunioes=[],oradores={},cfg=null,pessoas=[]}){
    const avisos=[];if(!pessoa||!reuniao)return avisos;
    if(reuniao.tipo==='fim'){const dir=dirigenteSentinela(reuniao.data,cfg,pessoas,oradores);if(dir&&dir.id===pessoa.id)avisos.push(dir.substituindo?'Substitui o dirigente de A Sentinela neste fim de semana':'É o dirigente de A Sentinela neste fim de semana');}
    // Só a mesma reunião (mesma data): designação em outra função de outro dia não gera aviso.
    Object.keys(FUNCOES).forEach(f=>{
      if(f!==funcao&&pessoasDe(reuniao,f).includes(pessoa.id))avisos.push('Já está como '+FUNCOES[f].nome+' nesta reunião');
    });
    (cfg?.semanasVmc||[]).filter(s=>!s.semReuniao&&s.data===reuniao.data).forEach(s=>{if(Object.values(s.pessoas||{}).includes(pessoa.id))avisos.push('Tem parte em Vida e Ministério nesta reunião');});
    const nome=normalizar(pessoa.nome);
    (oradores.programa||[]).forEach(p=>{
      if(p.data===reuniao.data&&!p.semDiscurso&&normalizar(p.nome)===nome)avisos.push('É o orador do discurso público neste dia');
    });
    (oradores.discursantes||[]).forEach(d=>{
      if(normalizar(d.nome)!==nome)return;
      const saidas=Array.isArray(d.saidas)?d.saidas:[];
      const fora=[...saidas,...(d.proxSaida?[{data:d.proxSaida,destino:d.destino}]:[])].find(s=>s&&s.data===reuniao.data);
      if(fora)avisos.push('Tem discurso fora neste dia'+(fora.destino?' ('+fora.destino+')':''));
    });
    const anterior=reunioes.filter(r=>valida(r)&&r.tipo===reuniao.tipo&&r.data<reuniao.data).sort((a,b)=>b.data.localeCompare(a.data))[0];
    // Compara somente a MESMA função: ter feito outra função na reunião anterior não conta.
    if(anterior&&pessoasDe(anterior,funcao).includes(pessoa.id))avisos.push('Fez '+FUNCOES[funcao].nome+' na reunião anterior ('+anterior.data.slice(8,10)+'/'+anterior.data.slice(5,7)+')');
    return [...new Set(avisos)];
  }

  const podeFazer=(p,funcao)=>p&&p.ativo!==false&&!!p.funcoes?.[funcao];

  // Ordena quem pode fazer a função: quem está há mais tempo sem fazer vem primeiro.
  // No fim de semana, o dirigente de A Sentinela do dia (ou o substituto) não entra em outras funções.
  function candidatos({reuniao,funcao,pessoas,reunioes,oradores,cfg=null}){
    const dir=reuniao.tipo==='fim'?dirigenteSentinela(reuniao.data,cfg,pessoas,oradores):null;
    return pessoas.filter(p=>podeFazer(p,funcao)&&p.id!==dir?.id).map(p=>{
      const ultima=ultimaVez(reunioes,p.id,funcao,reuniao.data);
      return {pessoa:p,ultima,avisos:conflitos({reuniao,pessoa:p,funcao,reunioes,oradores,cfg,pessoas})};
    }).sort((a,b)=>{
      if(!a.ultima!==!b.ultima)return a.ultima?1:-1;
      if(a.ultima!==b.ultima)return a.ultima.localeCompare(b.ultima);
      return a.pessoa.nome.localeCompare(b.pessoa.nome,'pt-BR');
    });
  }

  // Preenche só as vagas vazias, em ordem de data, sem conflitos e alternando as pessoas.
  function sugerir({reunioesAlvo,todas,pessoas,cfg,oradores}){
    const qtd=quantidades(cfg);
    const historico=new Map(todas.map(r=>[r.data,r]));
    const resultado=[];
    reunioesAlvo.slice().sort((a,b)=>a.data.localeCompare(b.data)).forEach(original=>{
      if(original.semReuniao){resultado.push(original);return;}
      const r={...original,pessoas:{...(original.pessoas||{})}};
      FUNCOES_POR_TIPO[r.tipo].forEach(funcao=>{
        const vagas=qtd[r.tipo][funcao];
        const atual=(r.pessoas[funcao]||[]).slice(0,vagas);
        while(atual.length<vagas)atual.push(null);
        r.pessoas[funcao]=atual;
        for(let i=0;i<vagas;i++){
          if(atual[i])continue;
          historico.set(r.data,r);
          // Zoom semanal: repete quem já está no Zoom na outra reunião da semana.
          if((funcao==='zoom'&&zoomSemanal(cfg))||(funcao==='indicadores'&&indicadoresSemanais(cfg))){
            const par=historico.get(parSemanal(r.data,r.tipo,cfg));
            const doPar=par&&!par.semReuniao?pessoasDe(par,funcao)[i]:null;
            if(doPar&&podeFazer(pessoas.find(p=>p.id===doPar),funcao)&&!conflitos({reuniao:r,pessoa:pessoas.find(p=>p.id===doPar),funcao,reunioes:[...historico.values()],oradores,cfg,pessoas}).length&&!Object.values(r.pessoas).some(ids=>(ids||[]).includes(doPar))){atual[i]=doPar;continue;}
          }
          const lista=candidatos({reuniao:r,funcao,pessoas,reunioes:[...historico.values()],oradores,cfg})
            .filter(c=>!Object.values(r.pessoas).some(ids=>(ids||[]).includes(c.pessoa.id)));
          const escolha=lista.find(c=>!c.avisos.length)||null;
          if(escolha)atual[i]=escolha.pessoa.id;
        }
      });
      historico.set(r.data,r);
      resultado.push(r);
    });
    return resultado;
  }

  // ── Saídas de campo ──
  const FUNCAO_CAMPO={chave:'dirigente_campo',nome:'Dirigente de campo',curto:'Dirigente',icone:'map-pinned'};
  function gruposCampo(cfg){return (Array.isArray(cfg?.campo?.grupos)?cfg.campo.grupos:[]).filter(g=>g&&g.id&&String(g.nome||'').trim());}
  function aplicarGrupoCampo(item,grupoId,cfg,pessoas){
    if(!grupoId)return {...item,grupoId:null,grupoNome:''};
    if(![0,6].includes(new Date(item.data+'T12:00:00').getDay()))throw new Error('Campo de grupo só pode ser marcado no sábado ou domingo.');
    const grupo=gruposCampo(cfg).find(g=>g.id===grupoId);if(!grupo)throw new Error('Escolha um grupo cadastrado.');
    const dirigente=pessoas.find(p=>p.id===grupo.superintendenteId&&p.ativo!==false);if(!dirigente)throw new Error('O grupo precisa ter um superintendente ativo cadastrado.');
    return {...item,grupoId:grupo.id,grupoNome:grupo.nome,dirigente:dirigente.id};
  }
  const MESES_CAMPO=4; // até quantos meses à frente dá para designar
  const horaValida=h=>/^([01]\d|2[0-3]):[0-5]\d$/.test(String(h||''));
  function locaisCampo(cfg){return (Array.isArray(cfg?.campo?.locais)?cfg.campo.locais:[]).filter(l=>l&&l.id&&String(l.nome||'').trim());}
  function saidasCampo(cfg){
    return (Array.isArray(cfg?.campo?.saidas)?cfg.campo.saidas:[])
      .filter(s=>s&&s.id&&Number.isInteger(Number(s.dia))&&Number(s.dia)>=0&&Number(s.dia)<=6)
      .map(s=>({id:String(s.id),dia:Number(s.dia),hora:horaValida(s.hora)?s.hora:'',localId:s.localId||''}))
      .sort((a,b)=>a.dia-b.dia||a.hora.localeCompare(b.hora));
  }
  const idCampo=(data,saidaId)=>data+'_'+saidaId;
  function datasDoDia(ano,mes,dia){
    const r=[],ultimo=new Date(ano,mes,0).getDate();
    for(let d=1;d<=ultimo;d++){const dt=new Date(ano,mes-1,d);if(dt.getDay()===dia)r.push(iso(dt));}
    return r;
  }
  // Último dia liberado: fim do mês atual + 4 meses.
  function limiteCampo(hoje){const d=new Date(hoje+'T12:00:00');return iso(new Date(d.getFullYear(),d.getMonth()+MESES_CAMPO+1,0));}
  const dentroDoLimiteCampo=(data,hoje)=>data<=limiteCampo(hoje);
  // Todas as saídas do mês (pelas saídas configuradas) + designações salvas de saídas que foram removidas.
  function campoDoMes(ano,mes,cfg,salvas=[]){
    const prefixo=ano+'-'+String(mes).padStart(2,'0'),mapa=new Map();
    saidasCampo(cfg).forEach(s=>datasDoDia(ano,mes,s.dia).forEach(data=>mapa.set(idCampo(data,s.id),{id:idCampo(data,s.id),data,saidaId:s.id,hora:s.hora,localId:s.localId,dirigente:null})));
    salvas.filter(c=>c&&c.data?.startsWith(prefixo)&&c.saidaId).forEach(c=>{
      const id=idCampo(c.data,c.saidaId),base=mapa.get(id);
      if(!base&&!c.dirigente&&!c.semSaida)return;
      mapa.set(id,{...(base||{id,data:c.data,saidaId:c.saidaId,hora:c.hora||'',localId:c.localId||''}),...c,id,removida:!base});
    });
    return [...mapa.values()].sort((a,b)=>a.data.localeCompare(b.data)||String(a.hora).localeCompare(String(b.hora)));
  }
  // Designação recorrente: a mesma pessoa em todas as datas daquela saída no mês (a partir de "aPartirDe").
  function recorrenciaCampo({saida,ano,mes,dirigente,aPartirDe,hoje,localId}){
    return datasDoDia(ano,mes,saida.dia).filter(d=>d>=aPartirDe&&dentroDoLimiteCampo(d,hoje))
      .map(data=>({id:idCampo(data,saida.id),data,saidaId:saida.id,hora:saida.hora,localId:localId??saida.localId,dirigente,recorrente:true}));
  }
  function ultimaVezCampo(campo,pessoaId,antesDe){
    let u=null;campo.forEach(c=>{if(c.dirigente===pessoaId&&!c.semSaida&&c.data<antesDe&&(!u||c.data>u))u=c.data;});return u;
  }
  function conflitosCampo({item,pessoaId,campo=[]}){
    const avisos=[];if(!pessoaId||!item)return avisos;
    campo.filter(c=>c.data===item.data&&c.id!==item.id&&c.dirigente===pessoaId&&!c.semSaida)
      .forEach(c=>avisos.push('Já dirige outra saída neste dia'+(c.hora?' ('+c.hora+')':'')));
    return avisos;
  }
  function candidatosCampo({item,pessoas,campo,reunioes}){
    return pessoas.filter(p=>p&&p.ativo!==false&&p.funcoes?.[FUNCAO_CAMPO.chave]).map(p=>({pessoa:p,ultima:ultimaVezCampo(campo,p.id,item.data),avisos:conflitosCampo({item,pessoaId:p.id,campo,reunioes})}))
      .sort((a,b)=>{if(!a.ultima!==!b.ultima)return a.ultima?1:-1;if(a.ultima!==b.ultima)return a.ultima.localeCompare(b.ultima);return a.pessoa.nome.localeCompare(b.pessoa.nome,'pt-BR');});
  }

  const api={gruposCampo,aplicarGrupoCampo,FUNCAO_CAMPO,MESES_CAMPO,horaValida,locaisCampo,saidasCampo,idCampo,datasDoDia,limiteCampo,dentroDoLimiteCampo,campoDoMes,recorrenciaCampo,ultimaVezCampo,conflitosCampo,candidatosCampo,FUNCOES,FUNCOES_POR_TIPO,TIPOS,QTD_PADRAO,GRUPOS,DIAS,ROTULOS_VAGAS,rotuloVaga,diaMeioDoAno,mostrarPergunta2027,parSemanal,zoomSemanal,indicadoresSemanais,segundaDaSemana,iso,normalizar,quantidades,diaFimDoAno,reunioesDoMes,pessoasDe,ultimaVez,tempoSem,conflitos,candidatos,sugerir,podeFazer,discursoFora,dirigenteSentinela};
  raiz.Regras=api;
  if(typeof module!=='undefined')module.exports=api;
})(typeof window!=='undefined'?window:globalThis);
