// As interações continuam disponíveis mesmo sem as bibliotecas de animação.
(()=>{
  const gsap=window.gsap;
  if(!gsap)return;
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const grid=document.getElementById('homeCalendar');
  const title=document.getElementById('calendarTitle');
  const swap=document.getElementById('agTroca');
  const preview=document.getElementById('agTrocaPreview');
  document.documentElement.classList.add('motion-ready');

  function enter(nodes,y=8,stagger=0){
    if(reduced.matches||!nodes.length)return;
    gsap.fromTo(nodes,{y,opacity:0},{y:0,opacity:1,duration:.22,stagger,
      ease:'power2.out',overwrite:true,clearProps:'transform,opacity'});
  }
  const panels=new MutationObserver(records=>{
    for(const el of new Set(records.map(r=>r.target))){
      if(el.matches('.mbg.open'))enter([el.querySelector('.modal')].filter(Boolean),12);
      if(el.matches('.page.active'))enter([el],5);
    }
  });
  document.querySelectorAll('.mbg,.page').forEach(el=>panels.observe(el,{attributes:true,attributeFilter:['class']}));
  swap.addEventListener('toggle',()=>{
    if(swap.open)enter(swap.querySelectorAll('.swap-body'),-5);
  });
  new MutationObserver(()=>enter([...preview.children],5,.045)).observe(preview,{childList:true});

  // Duas faces em 3D, projetadas no próprio texto do calendário, sem loop de renderização.
  let Object3D,turn;
  function prepare(){
    if(!reduced.matches&&!Object3D&&!navigator.connection?.saveData)
      import('/vendor/motion/three.core.min.js').then(module=>{Object3D=module.Object3D;}).catch(()=>{});
  }
  const visible=new IntersectionObserver(entries=>{
    if(entries.some(entry=>entry.isIntersecting)){prepare();visible.disconnect();}
  });
  visible.observe(title);
  reduced.addEventListener('change',()=>{
    if(reduced.matches)turn?.progress(1);
    else prepare();
  });
  function flip(previous,current,direction){
    turn?.kill();
    if(!Object3D||reduced.matches||!previous||!title.offsetWidth)return;
    const pivot=new Object3D();
    const faces=[previous,current].map((text,i)=>{
      const plane=new Object3D(),node=document.createElement('span');
      plane.rotation.x=-direction*i*Math.PI/2;
      plane.position.set(0,direction*i*12,(1-i)*12);
      pivot.add(plane);
      node.className=i?'month-face':'month-face month-old';
      if(!i)node.setAttribute('aria-hidden','true');
      node.textContent=text;
      return {plane,node};
    });
    pivot.position.z=-12;
    title.replaceChildren(...faces.map(f=>f.node));
    function draw(){
      pivot.updateMatrixWorld();
      for(const {plane,node} of faces){
        node.style.transform='matrix3d('+plane.matrixWorld.elements.join(',')+')';
        node.style.opacity=plane.matrixWorld.elements[10]**3;
      }
    }
    draw();
    turn=gsap.to(pivot.rotation,{x:direction*Math.PI/2,duration:.32,ease:'power2.out',onUpdate:draw,
      onComplete:()=>{if(title.contains(faces[1].node))title.textContent=current;}});
  }
  let last=title.textContent,direction=1;
  document.querySelector('.calendar-nav').addEventListener('click',event=>{
    direction=event.target.closest('button')===event.currentTarget.firstElementChild?-1:1;
  },true);
  new MutationObserver(()=>{
    const current=title.textContent;
    if(current===last)return;
    flip(last,current,direction);
    last=current;
    enter([...grid.querySelectorAll('.agenda-row')].slice(0,6),7,.025);
  }).observe(grid,{childList:true});
})();
