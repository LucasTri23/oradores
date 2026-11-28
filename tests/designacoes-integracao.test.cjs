const {test}=require('node:test'),assert=require('node:assert/strict');
const R=require('../designacoes/regras.js'),V=require('../designacoes/vmc.js');
test('indicadores semanais repetem o par; Zoom exige sua propria permissao',()=>{
  const pessoas=[{id:'p',nome:'Pedro',ativo:true,funcoes:{indicadores:true}}];
  assert.equal(R.podeFazer(pessoas[0],'zoom'),false);
  const cfg={diaMeio:3,diaFim:6,indicadoresSemanais:true,quantidades:{meio:{indicadores:1,zoom:0,microfones:0,audio_video:0},fim:{presidente:0,oracao:0,leitor:0,indicadores:1,zoom:0,microfones:0,audio_video:0}}};
  const [r]=R.sugerir({reunioesAlvo:[{data:'2026-12-05',tipo:'fim',pessoas:{}}],todas:[{data:'2026-12-02',tipo:'meio',pessoas:{indicadores:['p']}}],pessoas,cfg,oradores:{}});
  assert.deepEqual(r.pessoas.indicadores,['p']);assert.equal(R.indicadoresSemanais({}),false);
});
test('conflitos aparecem nas duas direcoes e sugestao evita participante de VMC',()=>{
  const pessoa={id:'p',nome:'Pedro',ativo:true,funcoes:{indicadores:true}},reuniao={data:'2026-12-02',tipo:'meio',pessoas:{indicadores:['p']}},semana={data:'2026-12-02',pessoas:{presidente:'p'},partes:[]};
  assert(R.conflitos({reuniao,pessoa,funcao:'indicadores',cfg:{semanasVmc:[semana]}}).some(a=>a.includes('Vida e')));
  assert(V.conflitos({semana,pessoa,vaga:{chave:'presidente'},reunioes:[reuniao]}).some(a=>a.includes('indicadores')));
  const cfg={semanasVmc:[semana],quantidades:{meio:{indicadores:1,zoom:0,microfones:0,audio_video:0}}};
  const [r]=R.sugerir({reunioesAlvo:[{...reuniao,pessoas:{}}],todas:[],pessoas:[pessoa],cfg,oradores:{}});
  assert.equal(r.pessoas.indicadores[0],null);
});
test('discurso de estudante aceita irmao cadastrado sem funcoes de orador',()=>{
  const s={partes:[{n:1,tipo:'discurso'}]},vaga=V.vagas(s).find(v=>v.parte===1);
  assert.equal(V.podeVaga({ativo:true,sexo:'M',funcoes:{estudante:false}},vaga,s),true);
  assert.equal(V.podeVaga({ativo:false,sexo:'M'},vaga,s),false);
  assert.equal(V.podeVaga({ativo:true,sexo:'F'},vaga,s),false);
});
