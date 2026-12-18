// Camada opcional. A aplicação continua responsável pela navegação e pelos dados.
(()=>{
  const gsap=window.gsap;
  if(!gsap)return;
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const root=document.documentElement;
  const active=new Set();
  function animate(target,options){
    const finish=()=>{active.delete(tween);options.onComplete?.();};
    const tween=gsap.to(target,{...options,onComplete:finish,onInterrupt:finish});
    active.add(tween);
    return tween;
  }
  function enter(nodes,distance=7){
    if(reduced.matches)return;
    nodes.slice(0,6).forEach((el,index)=>{
      if(!el?.getClientRects().length)return;
      gsap.killTweensOf(el,'--dz-reveal');
      el.style.setProperty('--dz-reveal','0');
      el.style.setProperty('--dz-distance',distance+'px');
      el.classList.add('dz-revealing');
      animate(el,{'--dz-reveal':1,duration:.23,delay:index*.035,ease:'power2.out',
        onComplete:()=>{
          el.classList.remove('dz-revealing');
          el.style.removeProperty('--dz-reveal');
          el.style.removeProperty('--dz-distance');
        }});
    });
  }
  reduced.addEventListener('change',()=>{
    if(reduced.matches)for(const tween of [...active])tween.progress(1);
  });

  const panels='.page,.panel,.secao,.mbg,.fundo,dialog.pub-dialog,[id^="view-"],.quadro-etapa,#quadroApp,#vApp,#vLogin,#vConvite,#vSaiu,#vBoasVindas';
  function reveal(el){
    if(reduced.matches||!el.getClientRects().length)return;
    if(el.matches('.mbg,.fundo'))return enter([el.querySelector('.modal,.janela')],12);
    if(el.matches('#sec-painel,#vApp')){
      const cards=[...el.querySelectorAll('#painelGrid > :not([hidden])')];
      if(cards.length)return enter(cards);
    }
    enter([el]);
  }
  const changes=new MutationObserver(records=>{
    const opened=new Set();
    for(const {target,attributeName,oldValue} of records){
      if(attributeName==='class'){
        const flag=target.matches('.mbg')?'open':'active';
        if(!target.classList.contains(flag)||(oldValue||'').split(/\s+/).includes(flag))continue;
      }
      opened.add(target);
    }
    for(const el of opened)reveal(el);
  });
  function track(){
    for(const el of document.querySelectorAll(panels)){
      const attr=el.matches('.page,.panel,.mbg')?'class':el.matches('dialog')?'open':'hidden';
      changes.observe(el,{attributes:true,attributeOldValue:true,attributeFilter:[attr]});
    }
  }
  root.classList.add('motion-ready');
  track();
  // O assistente do quadro constrói suas etapas no evento load.
  window.addEventListener('load',()=>{
    if(document.getElementById('quadroApp'))track();
    const first=[...document.querySelectorAll(panels)].find(el=>el.getClientRects().length);
    if(first&&!active.size)reveal(first);
  },{once:true});
  const swap=document.getElementById('agTroca');
  if(swap){
    swap.addEventListener('toggle',()=>{if(swap.open)enter([swap.querySelector('.swap-body')],-5);});
    const preview=document.getElementById('agTrocaPreview');
    new MutationObserver(()=>enter([...preview.children])).observe(preview,{childList:true});
  }

  // A folha temporária conserva o mês anterior enquanto a lista real já está disponível.
  const calendars=[
    ['calendarTitle','homeCalendar'],['mesTitulo','listaReunioes'],
    ['vmcMesTitulo','vmcLista'],['campoMesTitulo','listaCampo']
  ].map(([label,list])=>({title:document.getElementById(label),grid:document.getElementById(list)}))
    .filter(c=>c.title&&c.grid);
  if(!calendars.length)return;
  let Object3D,turn,frame;
  function prepare(){
    if(!reduced.matches&&!Object3D&&!navigator.connection?.saveData)
      import('/vendor/motion/three.core.min.js').then(module=>{Object3D=module.Object3D;}).catch(()=>{});
  }
  if('IntersectionObserver' in window){
    const observer=new IntersectionObserver(entries=>{
      if(entries.some(e=>e.isIntersecting)){observer.disconnect();prepare();}
    });
    calendars.forEach(c=>observer.observe(c.title));
  }
  function flip(grid,copy,direction){
    const box=grid.getBoundingClientRect();
    if(!box.width||!box.height||reduced.matches)return;
    const stage=document.createElement('div'),sheet=document.createElement('div');
    stage.className='dz-turn-stage';
    stage.inert=true;
    stage.setAttribute('aria-hidden','true');
    Object.assign(stage.style,{left:box.left+scrollX+'px',top:box.top+scrollY+'px',
      width:box.width+'px',height:Math.min(box.height,innerHeight*1.5)+'px'});
    sheet.className='dz-turn-sheet';
    sheet.style.transformOrigin=direction>0?'left center':'right center';
    for(const el of [copy,...copy.querySelectorAll('[id],[name],[autofocus]')]){
      el.removeAttribute('id');el.removeAttribute('name');el.removeAttribute('autofocus');
    }
    sheet.append(copy);
    stage.append(sheet);
    document.body.append(stage);
    const page=Object3D?new Object3D():null;
    const progress={value:0};
    turn=animate(progress,{value:1,duration:.46,ease:'power2.inOut',onUpdate(){
      const t=progress.value;
      const angle=-direction*t*Math.PI*.5;
      if(page){
        page.rotation.y=angle;
        page.rotation.z=direction*Math.sin(Math.PI*t)*.012;
        page.updateMatrix();
        sheet.style.transform='matrix3d('+page.matrix.elements.join(',')+')';
      }else sheet.style.transform='rotateY('+angle+'rad)';
      sheet.style.setProperty('--fold',Math.sin(Math.PI*t));
      sheet.style.opacity=Math.min(1,(1-t)*5);
    },onComplete:()=>stage.remove()});
  }
  document.addEventListener('click',event=>{
    const button=event.target.closest('.calendar-nav button,.mes-nav button');
    if(!button||button.disabled||reduced.matches)return;
    const calendar=calendars.find(c=>button.closest('.calendar-nav,.mes-nav').parentElement.contains(c.title));
    if(!calendar)return;
    cancelAnimationFrame(frame);
    turn?.progress(1);
    const {title,grid}=calendar;
    const before=title.textContent;
    if(!before||!grid.childElementCount||grid.getBoundingClientRect().top>=innerHeight)return;
    const copy=grid.cloneNode(true);
    const direction=button.title?.startsWith('Mês anterior')?-1:1;
    frame=requestAnimationFrame(()=>{
      if(before===title.textContent||reduced.matches)return;
      enter([title],direction*5);
      flip(grid,copy,direction);
    });
  },true);
  window.addEventListener('resize',()=>turn?.progress(1));
})();
