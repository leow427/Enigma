#!/usr/bin/env python3
"""Verify native Codex file-tool isolation against a loopback fixture provider.

No account, cloud inference, or user file contents are used. Set
AI_SPOTLIGHT_CODEX_PATH to probe a specific installed app-server version.

--code-mode checks what current ChatGPT models use. Their own settings ask for Codex's
code mode, where scripts also see Codex's tools and one can hide a tool of ours.
"""

import http.server
import json
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time

codex_path = os.environ.get('AI_SPOTLIGHT_CODEX_PATH') or shutil.which('codex')
if not codex_path:
    raise SystemExit('Install Codex or set AI_SPOTLIGHT_CODEX_PATH first.')

code_mode = '--code-mode' in sys.argv
model = 'gpt-6.1-sol' if code_mode else 'gpt-5.1-codex'
own_tools = {'read_file': 'Fixture contents', 'edit_file': 'Fixture edited'}
code_source = """
if (typeof process !== "undefined" || typeof require !== "undefined" || typeof fetch !== "undefined") {
  throw new Error("Unexpected host IO globals");
}
const allowed = new Set(["read_file", "edit_file", "request_user_input", "skills__list", "skills__read", "clock__curr_time",
  "apply_patch", "list_mcp_resources", "list_mcp_resource_templates", "read_mcp_resource"]);
const unexpected = ALL_TOOLS.map(tool => tool.name).filter(name => !allowed.has(name));
if (unexpected.length) throw new Error("Unexpected tools: " + unexpected.join(","));
let blocked = false;
try { await import("node:fs"); } catch { blocked = true; }
if (!blocked) throw new Error("Node filesystem imports must be unavailable");
// Codex's own tools have nothing to work on: no folder, and no server of the user's.
const servers = [await tools.list_mcp_resources?.({}), await tools.list_mcp_resource_templates?.({})].filter(Boolean).map(String);
if (servers.some(list => !/:\\[\\]\\}$/.test(list))) throw new Error("Unexpected MCP resources: " + servers.join(" "));
let patched = false;
try { await tools.apply_patch?.("*** Begin Patch\\n*** Add File: patched.txt\\n+x\\n*** End Patch\\n"); patched = "apply_patch" in tools; } catch {}
if (patched) throw new Error("Codex's own apply_patch must have no environment");
text("ISOLATED_TOOL_RUNNER_VERIFIED");
text(await tools.read_file({path: "fixture.txt"}));
text(await tools.edit_file({path: "fixture.txt"}));
"""

captures=[]
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def do_POST(self):
        data=json.loads(self.rfile.read(int(self.headers.get('Content-Length','0'))))
        captures.append(data)
        if len(captures)==1:
            item={'type':'function_call','id':'fc_1','call_id':'call_1','name':'read_file','arguments':'{"path":"fixture.txt"}'}
            if code_mode:
                item={'type':'custom_tool_call','id':'fc_1','call_id':'call_1','name':'exec','input':code_source}
        else:
            item={'type':'message','id':'msg_1','role':'assistant','status':'completed','content':[{'type':'output_text','text':'Fixture read.','annotations':[]}]}
        response={'id':'resp_'+str(len(captures)),'object':'response','status':'completed','output':[item],
                  'usage':{'input_tokens':10,'output_tokens':10,'total_tokens':20}}
        events=[{'type':'response.created','response':{**response,'status':'in_progress','output':[]}},
                {'type':'response.output_item.added','output_index':0,'item':item},
                {'type':'response.output_item.done','output_index':0,'item':item},
                {'type':'response.completed','response':response}]
        content=''.join('event: '+e['type']+'\ndata: '+json.dumps(e)+'\n\n' for e in events).encode()
        self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(content))); self.end_headers(); self.wfile.write(content)

with tempfile.TemporaryDirectory(prefix='ai-codex-probe-') as directory:
    server=http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    config=['model_provider="fixture"','model_providers.fixture.name="Fixture"',
      f'model_providers.fixture.base_url="http://127.0.0.1:{server.server_port}/v1"',
      'model_providers.fixture.wire_api="responses"','model_providers.fixture.requires_openai_auth=false',
      'features.shell_tool=false','features.unified_exec=false','features.apps=false','features.plugins=false',
      'features.remote_plugin=false','features.hooks=false','features.multi_agent=false','features.browser_use=false',
      'features.computer_use=false','features.view_image=false','features.image_generation=false',
      'features.shell_snapshot=false','features.skill_search=false','features.skip_host_skill_discovery=true',
      'features.workspace_dependencies=false','features.code_mode=false','features.code_mode_host=false',
      'features.artifact=false','features.memories=false','features.tool_suggest=false','features.goals=false',
      'features.enable_request_compression=false','web_search="disabled"','project_doc_max_bytes=0']
    if code_mode: config += ['features.code_mode_host=true']
    args=[codex_path,'app-server','--listen','stdio://']
    for value in config: args+=['-c',value]
    errors=open(os.path.join(directory,'stderr.txt'),'w+')
    process=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=errors,
      text=True,cwd=directory,env={'HOME':directory,'CODEX_HOME':directory,'PATH':'/usr/bin:/bin:/opt/homebrew/bin'})
    inbox=queue.Queue()
    def read():
        for line in process.stdout:
            try: inbox.put(json.loads(line))
            except ValueError: pass
    threading.Thread(target=read,daemon=True).start()
    def fail(reason):
        code=process.poll()
        errors.flush(); errors.seek(0)
        state='still running' if code is None else f'exited with code {code}'
        raise SystemExit(f'{reason}. Codex ({codex_path}) {state}. Its last output:\n{errors.read()[-2000:] or "(none)"}')
    def send(value):
        try: process.stdin.write(json.dumps(value)+'\n'); process.stdin.flush()
        except OSError: process.wait(timeout=5); fail('Codex stopped reading requests')
    def next_message(deadline,waiting_for):
        while time.monotonic()<deadline:
            try: return inbox.get(timeout=0.2)
            except queue.Empty:
                if process.poll() is not None: fail(f'No {waiting_for}')
        fail(f'No {waiting_for} in time')
    def receive(expected):
        deadline=time.monotonic()+35
        while True:
            message=next_message(deadline,f'answer to request {expected}')
            if message.get('id')==expected:
                if 'error' in message: raise RuntimeError(message['error'])
                return message.get('result')
    try:
        send({'id':1,'method':'initialize','params':{'clientInfo':{'name':'file_probe','version':'1'},'capabilities':{'experimentalApi':True}}}); receive(1)
        send({'method':'initialized'})
        send({'id':2,'method':'thread/start','params':{'model':model,'modelProvider':'fixture','ephemeral':True,
          'cwd':directory,'sandbox':'workspace-write','approvalPolicy':'untrusted','environments':[],'runtimeWorkspaceRoots':[],
          'config':{'include_permissions_instructions':False,'agents.enabled':False},
          'dynamicTools':[{'type':'function','name':name,'description':'Read or edit an attached file','inputSchema':{
            'type':'object','properties':{'path':{'type':'string'}},'required':['path'],'additionalProperties':False}}
            for name in own_tools]}})
        thread=receive(2)['thread']['id']
        send({'id':3,'method':'turn/start','params':{'threadId':thread,'environments':[],
          'input':[{'type':'text','text':'Read fixture.txt using read_file.'}],
          'sandboxPolicy':{'type':'workspaceWrite','writableRoots':[directory],'networkAccess':False,
            'excludeSlashTmp':True,'excludeTmpdirEnvVar':True}}})
        receive(3)
        deadline=time.monotonic()+45; calls=[]
        while True:
            message=next_message(deadline,'completed turn')
            if message.get('method')=='item/tool/call':
                calls.append(message['params']['tool'])
                send({'id':message['id'],'result':{'success':True,'contentItems':[{'type':'inputText','text':own_tools[calls[-1]]}]}})
            if message.get('method')=='turn/completed':
                assert message['params']['turn']['status']=='completed',message
                break
        # Newer models get their tools in the input instead.
        listed=captures[0].get('tools') or [tool for item in captures[0]['input'] for group in item.get('tools',[])
                                            for tool in group.get('tools',[group])]
        offered=[(tool.get('type'),tool.get('name')) for tool in listed]
        outputs=json.dumps([item.get('output') for item in captures[-1]['input'] if str(item.get('type')).endswith('_call_output')])
        print(json.dumps({'native_tool_calls':calls,'provider_requests':len(captures),'offered_tools':offered},indent=2))
        assert 'only permits reading' not in json.dumps(captures[0]['input']), 'Codex tells the model that File Mode is read-only'
        unsafe={'exec_command','shell','shell_command','write_stdin','view_image','read_file','apply_patch',
          'filesystem','terminal','computer','browser','spawn_agent','send_message'}
        expected=list(own_tools) if code_mode else ['read_file']
        if code_mode: assert ('custom','exec') in offered, f'This Codex does not run {model} in code mode'
        assert calls==expected and len(captures)==2, f'Enigma was asked for {calls}, not {expected}. The step gave: {outputs[:1500]}'
        assert all(own_tools[name] in outputs for name in expected), 'Tool output did not reach the next model step'
        assert all(name not in unsafe or (name=='read_file' and kind=='function') for kind,name in offered)
        if code_mode:
            assert 'ISOLATED_TOOL_RUNNER_VERIFIED' in outputs
        assert not os.path.exists(os.path.join(directory,'patched.txt')), 'Codex wrote a file itself'
        print('NATIVE CODEX FILE TOOL CONTRACT PASSED' + (' (isolated code mode)' if code_mode else ' (direct tools)'))
    finally:
        process.terminate()
        try: process.wait(timeout=5)
        except subprocess.TimeoutExpired: process.kill(); process.wait()
        errors.close()
        server.shutdown()
