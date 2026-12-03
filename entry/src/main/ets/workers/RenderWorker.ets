import { worker, ThreadWorkerGlobalScope, MessageEvents } from '@kit.ArkTS';
import spk from 'libspektra.so';

/**
 * 渲染 Worker。
 *
 * 引擎的所有调用（建引擎、开图、调参、渲染）都在这个线程里做，
 * 主线程只负责把回来的像素塞进 PixelMap 显示。这样拖动滑杆时界面不会被
 * 一次 0.2–1 秒的渲染冻住 —— 这是手机上能不能"边拖边看"的分界线。
 *
 * 原生库在两个线程里是同一份 .so（同一进程、同一份全局数据），所以引擎
 * 与会话只由本线程创建和使用，主线程不碰。
 */

interface Cmd {
  type: string;
  dir?: string;
  buffer?: ArrayBuffer;
  width?: number;
  height?: number;
  channels?: number;
  maxEdge?: number;
  params?: string;
  tier?: string;
}

interface Reply {
  type: string;
  ok: boolean;
  message?: string;
  data?: ArrayBuffer;
  width?: number;
  height?: number;
  ms?: number;
  reprint?: number;
  printOnly?: number;
  hasAeEv?: number;
  aeEv?: number;
  stocks?: string;
  probe?: string;
  openMs?: number;
  tier?: string;
  stats?: string;
  histogram?: ArrayBuffer;
}

const port: ThreadWorkerGlobalScope = worker.workerPort;

function reply(r: Reply, transfer?: ArrayBuffer[]): void {
  if (transfer !== undefined && transfer.length > 0) {
    port.postMessage(r, transfer);
  } else {
    port.postMessage(r);
  }
}

function fail(type: string, e: Object): void {
  const err = e as Error;
  const msg: string = err && err.message ? err.message : JSON.stringify(e);
  reply({ type: type, ok: false, message: msg + ' | ' + spk.lastError() });
}

port.onmessage = (e: MessageEvents) => {
  const cmd = e.data as Cmd;
  try {
    if (cmd.type === 'init') {
      const caps: string = spk.createEngine(cmd.dir as string);
      const stocks: string = spk.listStocks();
      reply({ type: 'ready', ok: true, stocks: stocks, message: caps });
    } else if (cmd.type === 'open') {
      const opened = spk.openPhoto(cmd.buffer as ArrayBuffer, cmd.width as number,
        cmd.height as number, cmd.channels as number, cmd.maxEdge as number,
        cmd.params as string);
      reply({
        type: 'opened', ok: true, width: opened.width, height: opened.height,
        openMs: opened.openMs, probe: opened.inputProbe
      });
    } else if (cmd.type === 'params') {
      const r: string = spk.setParams(cmd.params as string);
      reply({ type: 'params', ok: true, message: r });
    } else if (cmd.type === 'render') {
      const result = spk.renderPhoto(cmd.tier as string);
      reply({
        type: 'frame', ok: true, data: result.data, width: result.width,
        height: result.height, ms: result.elapsedMs, reprint: result.reprint,
        printOnly: result.printOnly, tier: cmd.tier as string,
        hasAeEv: result.hasAutoExposureEv, aeEv: result.autoExposureEv,
        histogram: result.histogram
      }, [result.data]);
    } else if (cmd.type === 'latitude') {
      // 场景宽容度：只测不渲染（但要跑 GPU，所以必须在 worker 这条线程上）。
      // 变量别叫 reply —— 这一层 reply 是上面的发送函数，同名会把函数遮住。
      const data: string = spk.sceneLatitude(cmd.params !== undefined ? cmd.params : '');
      reply({ type: 'latitude', ok: true, message: data });
    } else if (cmd.type === 'solve') {
      // 自动配光：只测不写，结果交给主线程显示与记录
      const solved: string = spk.solvePhoto(cmd.params !== undefined ? cmd.params : 'both');
      reply({ type: 'solved', ok: true, message: solved });
    } else if (cmd.type === 'export') {
      // 导出走 full 档：原生尺寸。先确保输出是目标色彩空间，再重印。
      // （预览一直用 sRGB，所以这里不需要还原。）
      spk.setParams('{"output_color_space":"sRGB"}');
      const result = spk.renderPhoto('full');
      reply({
        type: 'exported', ok: true, data: result.data, width: result.width,
        height: result.height, ms: result.elapsedMs, reprint: result.reprint,
        printOnly: result.printOnly, stats: result.stats
      }, [result.data]);
    } else if (cmd.type === 'close') {
      spk.closePhoto();
      reply({ type: 'closed', ok: true });
    }
  } catch (err) {
    fail(cmd.type, err as Object);
  }
};
