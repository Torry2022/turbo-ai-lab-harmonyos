// node scripts/test_startup_focus.cjs <path/to/typescript.js>
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8')
  .replace(/\r\n/g, '\n').replace('struct Index', 'class Index');
const ast = ts.createSourceFile('Index.ts', source, ts.ScriptTarget.Latest, true);
const page = ast.statements.find(ts.isClassDeclaration);
const names = ['modalFocusId', 'updateModalFocus', 'finishLaunch', 'dismissDecisionDialog',
  'showMenuInfo', 'switchHelpPage', 'closeHelpDialog', 'backHelpDialog'];
const methods = page.members.filter(member => names.includes(member.name?.text)).map(member => member.getText(ast));
assert.equal(methods.length, names.length);
const pending = new Map();
let nextTimer = 0;
const calls = [];
const keyboardModes = [];
const animations = [];
const frames = [];
let completedLaunches = 0;
const context = { exports: {}, KeyboardAvoidMode: { OFFSET: 2, RESIZE: 1 }, DIALOG_MOTION_DURATION: 200, Curve: { EaseIn: 'ease-in', EaseOut: 'ease-out' },
  StreamingDisplayFrame: class { constructor(callback) { this.callback = callback; } },
  themeService: { finishLaunch: () => { completedLaunches++; } },
  setTimeout: (callback, delay) => { const id = ++nextTimer; pending.set(id, { callback, delay }); return id; },
  clearTimeout: id => pending.delete(id) };
vm.runInNewContext(ts.transpileModule(`export class FocusPage { ${methods.join('\n')} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
}).outputText, context);
const instance = new context.exports.FocusPage();
Object.assign(instance, { viewModel: { knowledgeConfirmAction: '' }, focusScope: '', shareReplyId: 0, focusTimer: -1, showLaunch: true,
  launchOpacity: 1, launchExiting: false,
  apiUsageMode: '', helpDialog: '', helpOpenedFromSettings: false, helpContentOpacity: 1, helpPageChanging: false, showLayaDecision: false });
instance.getUIContext = () => ({
  setKeyboardAvoidMode: mode => keyboardModes.push(mode),
  animateTo: (options, change) => { animations.push(options); change(); },
  postFrameCallback: frame => { frames.push(frame.callback); },
  getFocusController: () => ({
    clearFocus: () => calls.push('root'), requestFocus: id => calls.push(id)
  })
});
function flush() {
  const timers = [...pending.values()]; pending.clear();
  timers.forEach(timer => timer.callback());
}
instance.updateModalFocus(); flush();
assert.deepEqual(calls, [], 'The launch overlay must not focus a control behind it');
instance.finishLaunch();
assert.equal(instance.showLaunch, true, 'Keep the complete launch layer mounted throughout the fade');
assert.equal(instance.launchOpacity, 0);
assert.equal(completedLaunches, 0);
assert.deepEqual(calls, [], 'The input focus stays behind the overlay until fading finishes');
instance.finishLaunch();
assert.equal(animations.length, 1, 'Repeated image callbacks cannot start another launch exit');
animations[0].onFinish();
assert.equal(instance.showLaunch, false);
assert.equal(completedLaunches, 1);
flush();
assert.deepEqual(calls, ['root'], 'Finishing launch clears focus to the page root');
instance.updateModalFocus(); flush();
assert.equal(calls.length, 1, 'Runtime refreshes preserve focus after the user taps an input');
instance.viewModel.showModelLoadDialog = true;
instance.updateModalFocus(); flush();
assert.equal(calls.at(-1), 'load-dialog');
instance.viewModel.showModelLoadDialog = false;
instance.updateModalFocus();
assert.equal(instance.dialogExitBlocking, true);
assert.equal([...pending.values()][0].delay, 220);
flush();
assert.equal(calls.at(-1), 'root', 'Closing a dialog cannot restore a previously focused text editor');
assert.equal(instance.dialogExitBlocking, false);
for (const name of ['market-dialog', 'decision-dialog']) {
  instance.viewModel.showModelMarketDialog = name === 'market-dialog';
  instance.showDecision = name === 'decision-dialog';
  instance.updateModalFocus(); flush();
  assert.equal(calls.at(-1), name);
  assert.equal(keyboardModes.at(-1), 2, 'Use the system offset avoidance for a model dialog');
  instance.viewModel.showModelMarketDialog = false;
  instance.showDecision = false;
  instance.updateModalFocus(); flush();
  assert.equal(keyboardModes.at(-1), 1, 'Restore the main view keyboard mode');
}

instance.showDecision = true;
instance.viewModel.showModelLoadDialog = true;
assert.equal(instance.modalFocusId(), 'load-dialog', 'A load started from decision trial owns modal focus');
instance.viewModel.dismissTopDialogIfIdle = () => {
  instance.viewModel.showModelLoadDialog = false;
  return true;
};
assert.equal(instance.dismissDecisionDialog(), true);
assert.equal(instance.modalFocusId(), 'decision-dialog', 'Dismissing loading keeps the decision form open');
assert.equal(instance.dismissDecisionDialog(), true);
instance.helpDialog = 'settings';
instance.updateModalFocus();
instance.helpDialog = '';
instance.apiUsageMode = 'overview';
instance.updateModalFocus(); flush();
assert.equal(calls.at(-1), 'api-usage-dialog', 'Pending focus follows the current dialog');
instance.apiUsageMode = '';
instance.helpDialog = 'settings';
const settingsFocus = instance.modalFocusId();
function finishHelpTransition(from, to) {
  assert.equal(instance.helpDialog, from, 'Keep the current page while its content fades');
  assert.equal(instance.helpContentOpacity, 0.1);
  assert.equal(animations.at(-1).duration, 80);
  animations.at(-1).onFinish();
  assert.equal(instance.helpDialog, to);
  assert.equal(instance.helpContentOpacity, 0.1, 'Switch layout before revealing the next page');
  frames.shift()();
  assert.equal(animations.at(-1).duration, 150);
  assert.equal(instance.helpContentOpacity, 1);
  animations.at(-1).onFinish();
}
instance.showMenuInfo(true);
finishHelpTransition('settings', 'about');
assert.equal(instance.modalFocusId(), settingsFocus, 'Settings and About share a focus scope');
instance.switchHelpPage('licenses');
finishHelpTransition('about', 'licenses');
instance.switchHelpPage('license');
finishHelpTransition('licenses', 'license');
instance.backHelpDialog();
finishHelpTransition('license', 'licenses');
instance.backHelpDialog();
finishHelpTransition('licenses', 'about');
instance.backHelpDialog();
finishHelpTransition('about', 'settings');
instance.backHelpDialog();
assert.equal(instance.helpDialog, '');
instance.showMenuInfo(true);
instance.backHelpDialog();
assert.equal(instance.helpDialog, '', 'About opened directly closes from the overview');
assert(source.includes(".focusable(!this.showLaunch && !this.dialogExitBlocking && this.modalFocusId() === 'app-content')"));
console.log('PASS startup and dialog exit avoid input focus, user input and modal focus remain available');

// Launch system bars can be dark while page materials already use the saved appearance.
{
  const stored = new Map();
  const color = { COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1, COLOR_MODE_NOT_SET: -1 };
  const themeContext = { exports: {}, AppStorage: { setOrCreate: (key, value) => stored.set(key,value) },
    require: name => name === '@kit.AbilityKit' ? {ConfigurationConstant:{ColorMode:color}} :
      name === '@kit.ArkData' ? {preferences:{getPreferencesSync:()=>({getSync:()=> 'light'})}} :
      name === '@kit.BasicServicesKit' ? {deviceInfo:{deviceType:'phone',apiAvailable:()=>true}} :
      name === '@kit.PerformanceAnalysisKit' ? {hilog:{warn:()=>{}}} : {} };
  const themeSource = fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/services/ThemeService.ets'),'utf8');
  for (const [deviceType, available, expected] of [
    ['phone', true, true], ['phone', false, false], ['tablet', true, false], ['2in1', true, false]
  ]) {
    const deviceContext = { ...themeContext, exports: {}, require: name => name === '@kit.BasicServicesKit' ?
      {deviceInfo:{deviceType,apiAvailable:version=>{assert.equal(version,'26.0.0');return available;}}} :
      themeContext.require(name) };
    vm.runInNewContext(ts.transpileModule(themeSource,{compilerOptions:{module:ts.ModuleKind.CommonJS,
      target:ts.ScriptTarget.ES2021}}).outputText,deviceContext);
    assert.equal(deviceContext.exports.PHONE_LAYOUT_FULL_SCREEN,expected);
  }
  vm.runInNewContext(ts.transpileModule(themeSource,{compilerOptions:{module:ts.ModuleKind.CommonJS,
    target:ts.ScriptTarget.ES2021}}).outputText,themeContext);
  const theme = themeContext.exports.themeService;
  const config = {colorMode:color.COLOR_MODE_LIGHT};
  theme.initialize({config,getApplicationContext:()=>({setColorMode:mode=>{config.colorMode=mode;}}),
    resourceManager:{getColorByNameSync:()=>0xffeeeeee}});
  const bars=[];
  theme.attachWindow({setWindowBackgroundColor:()=>{},setWindowSystemBarProperties:value=>{
    bars.push(value);return Promise.resolve();}});
  assert.equal(stored.get('darkAppearance'),false);
  assert.equal(bars.at(-1).isStatusBarLightIcon,true);
  theme.finishLaunch();
  assert.equal(stored.get('darkAppearance'),false);
  assert.equal(bars.at(-1).isStatusBarLightIcon,false);
  config.colorMode=color.COLOR_MODE_DARK;
  theme.updateWindow();
  assert.equal(stored.get('darkAppearance'),true);
  console.log('PASS launch bar appearance cannot temporarily darken light page materials');
}
