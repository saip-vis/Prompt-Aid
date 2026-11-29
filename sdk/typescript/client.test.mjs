import {test} from 'node:test';
import assert from 'node:assert/strict';
import {PromptAidClient} from '../../.build/typescript/client.js';
const token='x'.repeat(40);
test('client constrains destination and rejects implicit approval',()=>{
  for(const address of ['https://example.com','http://localhost:4318','http://127.0.0.1:4318?token=x','http://user@127.0.0.1:4318'])assert.throws(()=>new PromptAidClient(address,token));
  const client=new PromptAidClient('http://127.0.0.1:4318',token);
  assert.throws(()=>client.startBuild({approved:false}));assert.throws(()=>client.getBuild('../secret'));
});
test('client sends private auth headers, uses event cursors and reads comparison',async()=>{
  const requests=[];
  const client=new PromptAidClient('http://127.0.0.1:4318',token,{fetch:async(url,options)=>{
    requests.push([url,options]);return Response.json({events:[],mode:'within_run',replay:[]});}});
  await client.events('job-1',12);await client.comparison('job-1','job-2');
  assert.equal(requests[0][0].search,'?after=12');assert.equal(requests[0][1].headers.Authorization,`Bearer ${token}`);
  assert.equal(requests[0][1].redirect,'error');assert.equal(requests[1][0].search,'?baseline_id=job-2');
  assert.ok(!requests[0][0].href.includes(token));
});
test('client handles service failures and bounded responses without echoing bodies',async()=>{
  for(const response of [new Response('private detail',{status:401}),new Response('not json'),Response.json({value:'x'.repeat(1000001)})]) {
    const client=new PromptAidClient('http://127.0.0.1:4318',token,{fetch:async()=>response});
    await assert.rejects(client.listBuilds(),error=>!error.message.includes(token)&&!error.message.includes('private detail'));
  }
});
test('correction APIs preserve explicit approval and project scope',async()=>{
  const requests=[];
  const client=new PromptAidClient('http://127.0.0.1:4318',token,{fetch:async(url,options)=>{
    requests.push([url,options]);return Response.json({cases:[],retired:true,status:'passed'});}});
  assert.throws(()=>client.rememberCorrection('job-1',{approved:false}));
  assert.throws(()=>client.retireCorrection('memory-1','/project',{approved:false}));
  await client.corrections('/project with spaces');
  await client.rememberCorrection('job-1',{body:'USD 12',expected:{budget:12,currency:'USD',deadline:null,deliverables:[],needs_review:false},reason:'Verified amount',synthetic:true,approved:true});
  await client.retireCorrection('memory-1','/project with spaces',{approved:true});
  await client.auditChecks('job-1');
  assert.equal(requests[0][0].searchParams.get('root'),'/project with spaces');
  assert.equal(JSON.parse(requests[1][1].body).approved,true);
  assert.equal(JSON.parse(requests[2][1].body).root,'/project with spaces');
  assert.equal(requests[3][0].pathname,'/builds/job-1/audit');
});

test('chat import is read only by default and requires explicit cross-project selection',async()=>{
  const requests=[];const client=new PromptAidClient('http://127.0.0.1:4318',token,{fetch:async(url,options)=>{requests.push([url,options]);return Response.json({context:'Reviewed text'});}});
  await client.importChat('/project','codex://threads/chat-id');
  await client.importChat('/project','chat-id',{referenceOnly:true});
  assert.equal(requests[0][0].pathname,'/chats/import');
  assert.equal(JSON.parse(requests[0][1].body).reference_only,false);
  assert.equal(JSON.parse(requests[1][1].body).reference_only,true);
});

test('timed sessions and project additions preserve explicit approval',async()=>{
  const requests=[];const client=new PromptAidClient('http://127.0.0.1:4318',token,{fetch:async(url,options)=>{requests.push([url,options]);return Response.json({root:'/new',roots:['/new']});}});
  assert.throws(()=>client.createProject('/new',{approved:false}));
  assert.throws(()=>client.openProject('/new',{approved:false}));
  assert.throws(()=>client.resumeBuild('run-1',{answer:'Continue',approved:false}));
  await client.createProject('/new',{approved:true});await client.pauseBuild('run-1');await client.resumeBuild('run-1',{answer:'Continue approved scope',approved:true,max_seconds:60});await client.projectFromChat('chat-id');
  assert.equal(requests[0][0].pathname,'/projects/new');assert.equal(JSON.parse(requests[0][1].body).approved,true);
  assert.equal(requests[1][0].pathname,'/builds/run-1/pause');assert.equal(requests[2][0].pathname,'/builds/run-1/resume');assert.equal(requests[3][0].pathname,'/projects/chat');
});
