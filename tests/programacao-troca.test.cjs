const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm');

function setup(){
  const campos={agId:{value:''},agData:{value:'2027-08-22'},agEspecial:{},agSemDiscurso:{},agTrocaDestino:{value:'b'},agTrocar:{}};
  const ctx={
    document:{getElementById:id=>campos[id],addEventListener(){}},
    programa:[],discursos:[],bloqueados:new Set(),fD:d=>d,
    isoLocal:d=>[d.getFullYear(),String(d.getMonth()+1).padStart(2,'0'),String(d.getDate()).padStart(2,'0')].join('-'),
    closeM(){},renderHome(){},renderMinha(){},toast(){},FF:{}
  };
  vm.runInNewContext(fs.readFileSync('assets/js/features/schedule.js','utf8'),ctx);
  return {ctx,campos};
}

test('tema 7 usa o intervalo da data escolhida e recalcula ao mudar a data',async()=>{
  const {ctx,campos}=setup();
  ctx.discursos=[{id:'x',temaNum:7,data:'2026-01-11'}];
  let avisos=0;
  ctx.confirmarTemaRepetido=async()=>{avisos++;return true;};
  await ctx.verificarUsoTema(7);
  assert.equal(avisos,0);
  campos.agData.value='2027-01-11';
  await ctx.verificarUsoTema(7);
  assert.equal(avisos,1);
  campos.agData.value='2027-01-12';
  await ctx.verificarUsoTema(7);
  assert.equal(avisos,1);
});

test('troca mantém as datas e os IDs e leva os dados de cada discurso juntos',async()=>{
  const {ctx,campos}=setup();
  campos.agId.value='a';
  const a={id:'a',data:'2099-12-19',nome:'Ana',temaNum:7,canticoNum:10};
  const b={id:'b',data:'2099-12-26',nome:'Beto',obs:'Imagens'};
  ctx.programa=[a,b,{id:'c',data:'2099-12-27',semDiscurso:true,nome:'Evento'}];
  assert.equal(ctx.discursosParaTroca().length,2);
  let gravacoes=0;
  ctx.FF.salvarTrocaPrograma=async()=>{gravacoes++;};
  ctx.confirmarModal=async()=>false;
  await ctx.trocarDatasAgend();
  assert.equal(gravacoes,0);
  ctx.confirmarModal=async()=>true;
  await ctx.trocarDatasAgend();
  assert.equal(gravacoes,1);
  assert.deepEqual({...ctx.programa[0]},{...b,id:a.id,data:a.data});
  assert.deepEqual({...ctx.programa[1]},{...a,id:b.id,data:b.data});
});
