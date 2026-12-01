const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');

function setup(role='owner',configured=true){
  const calls=[],dialogs=[];
  function el(){return {children:[],append(...xs){this.children.push(...xs);},appendChild(x){this.children.push(x);},setAttribute(){},addEventListener(){},focus(){},remove(){},close(){},showModal(){dialogs.push(this);}};}
  const ctx={window:{},localStorage:{setItem(){}},document:{createElement:el,body:el()}};
  vm.createContext(ctx);vm.runInContext(fs.readFileSync('assets/shared/conta.js','utf8'),ctx);
  const c=ctx.window.Conta;
  c.usarCliente({from(table){return {select(){return this;},eq(){return this;},async maybeSingle(){return {data:table==='workspace_members'?{workspace_id:'w',role,modules:['oradores','designacoes'],readonly:['designacoes']}:{name:'Central',enabled_modules:['designacoes'],modules_configured_at:configured?'date':null}};}};},async rpc(name,args){calls.push({name,args});return {error:null};}});
  return {c,calls,dialogs,ctx};
}

test('módulos ativos limitam proprietário e preservam permissões individuais',async()=>{
  for(const role of ['owner','editor']){
    const {c}=setup(role),v=await c.vinculo({id:'u'});
    assert.equal(c.podeVer(v,'oradores'),false);
    assert.equal(c.podeVer(v,'designacoes'),true);
    assert.equal(c.podeEditar(v,'designacoes'),role==='owner');
  }
});
test('somente proprietário salva seleção não vazia',async()=>{
  const {c,calls}=setup();const v=await c.vinculo({id:'u'});
  await assert.rejects(c.salvarModulos({...v,role:'editor'},['oradores']));
  await assert.rejects(c.salvarModulos(v,[]));
  await assert.rejects(c.salvarModulos(v,['invalido']));assert.equal(calls.length,0);
  await c.salvarModulos(v,['oradores']);assert.equal(calls[0].name,'set_workspace_modules');
  assert.equal(c.podeVer(v,'oradores'),true);assert.equal(c.podeVer(v,'designacoes'),false);
});

test('Publicações tem acesso independente e só é liberado quando ativo e permitido',async()=>{
  const {c}=setup('owner'),v=await c.vinculo({id:'u'});assert.equal(c.podeVer(v,'publicacoes'),false);
  await c.salvarModulos(v,['publicacoes']);assert.equal(c.podeEditar(v,'publicacoes'),true);assert.equal(c.podeVer(v,'designacoes'),false);
  const member=setup('editor');const m=await member.c.vinculo({id:'u'});m.modulosAtivos=['publicacoes'];assert.equal(member.c.podeVer(m,'publicacoes'),false);
});

test('Quadro de anúncios pode ser liberado sem editar Oradores ou Designações',async()=>{
  const {c}=setup(),v=await c.vinculo({id:'u'});assert.equal(c.podeVer(v,'quadro'),false);await c.salvarModulos(v,['oradores','quadro']);
  const consulta={...v,role:'editor',modulos:['quadro'],somenteLeitura:['quadro']};assert(c.podeVer(consulta,'quadro'));assert(!c.podeEditar(consulta,'quadro'));assert(!c.podeVer(consulta,'oradores'));assert(!c.podeEditar(consulta,'designacoes'));
});
test('primeiro acesso do proprietário aguarda escolha; membro não recebe diálogo',async()=>{
  const {c,dialogs,calls}=setup('owner',false);let ready=false;
  const pending=c.vinculo({id:'u'}).then(v=>{ready=true;return v;});
  await new Promise(r=>setImmediate(r));assert.equal(ready,false);assert.equal(dialogs.length,1);
  const save=dialogs[0].children.find(e=>e.textContent==='Salvar módulos da congregação');await save.onclick();
  const v=await pending;assert.equal(v.modulosConfigurados,true);assert.equal(calls.length,1);
  const member=setup('editor',false);await member.c.vinculo({id:'u'});assert.equal(member.dialogs.length,0);
});
test('ícone é quadrado e manifesto corresponde ao arquivo real',()=>{
  const m=JSON.parse(fs.readFileSync('manifest.webmanifest','utf8')),b=fs.readFileSync('.'+m.icons[0].src);
  const w=b.readUInt32BE(16),h=b.readUInt32BE(20);assert.equal(w,h);assert.equal(m.icons[0].sizes,`${w}x${h}`);
});
test('na página inicial, o primeiro acesso do proprietário abre o assistente em vez da janela de módulos',async()=>{
  const {c,dialogs,ctx}=setup('owner',false);let recebido=null,liberar;
  ctx.window.DesignaPrimeiroAcesso=v=>{recebido=v;return new Promise(r=>liberar=r);};
  let pronto=false;const pending=c.vinculo({id:'u'}).then(v=>{pronto=true;return v;});
  await new Promise(r=>setImmediate(r));
  assert.equal(dialogs.length,0);assert.equal(recebido.workspaceId,'w');assert.equal(pronto,false);
  liberar(true);const v=await pending;assert.equal(v.workspaceId,'w');
  const membro=setup('editor',false);membro.ctx.window.DesignaPrimeiroAcesso=()=>{throw new Error('não deveria abrir');};await membro.c.vinculo({id:'u'});
});

test('settings permission is independent and owner always retains it',()=>{const {c}=setup();assert.equal(c.acessoDe({role:'owner',can_configure:false}).podeConfigurar,true);assert.equal(c.acessoDe({role:'editor',modules:['oradores'],readonly:[],can_configure:false}).podeConfigurar,false);assert.equal(c.acessoDe({role:'editor',modules:['oradores'],readonly:[],can_configure:true}).podeConfigurar,true);});
test('settings store refuses writes before any database call',async()=>{const store=require('../assets/shared/config-store.js').criar({from(){throw Error('Database must not be called');}},{podeConfigurar:false},{},{podeEditar(){return true;}});await assert.rejects(store.salvar('config','app',{}),/prefer/);});

test('hidden settings cannot be edited even with an old edit flag',()=>{const {c}=setup();const access=c.acessoDe({role:'editor',modules:['oradores'],can_view_config:false,can_configure:true});assert.equal(access.podeVerConfig,false);assert.equal(access.podeConfigurar,false);assert.equal(c.acessoDe({role:'owner',can_view_config:false}).podeVerConfig,true);});
