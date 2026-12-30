import { App, AppView, Efb } from '@microsoft/msfs-efb-api';
import { FSComponent, Subject, FlightPlanRouteManager } from '@microsoft/msfs-sdk';
import { connect } from './route.js';

const message = Subject.create('等待 Windows Bridge 连接');
const labels = {
    connected:'已连接 Bridge', requested:'已请求航电航路，等待机载应答',
    reply:'已将机载应答转发至 Bridge', invalid:'机载航路格式不支持',
    unsupported:'航电请求接口不可用', busError:'CommBus 通信失败'
};

function getManager() {
    if (FlightPlanRouteManager && FlightPlanRouteManager.getManager) return FlightPlanRouteManager.getManager();
    // Older EFB hosts may expose Coherent but lack the SDK convenience wrapper.
    return new Promise(resolve => {
        const listener = RegisterViewListener('JS_LISTENER_PLANNEDROUTE', () => resolve({
            requestAvionicsRoute: () => listener.call('REQUEST_AVIONICS_ROUTE'),
            avionicsRouteRequestResponse: {
                on: fn => listener.on('AvionicsRouteRequestResponse',
                    (route,requestId) => fn(null,{route,requestId}))
            }
        }));
    });
}

class AeroView extends AppView {
    render() {
        return FSComponent.buildComponent('div', {ref:this.rootRef,
            style:'height:100%;padding:8%;background:#0c1c2e;color:white;font-size:24px'},
            FSComponent.buildComponent('h2', {}, 'AeroEFB'),
            FSComponent.buildComponent('p', {style:'color:#59deef'}, message),
            FSComponent.buildComponent('p', {}, '只读航电连接 · 无需停留在此页面'));
    }
}

class AeroEFB extends App {
    get name() { return 'AeroEFB'; }
    get icon() { return 'coui://html_ui/efb_ui/efb_apps/AeroEFB/icon.svg'; }
    async install() {
        // Attach in the installation hook, independently of view opening/closing.
        try {
            if (typeof RegisterCommBusListener !== 'function') Include.addScript('/JS/Services/CommBus.js');
            let tries = 0;
            const start = () => {
                if (typeof RegisterCommBusListener !== 'function' && ++tries < 100) {
                    setTimeout(start, 100);
                    return;
                }
                try {
                    this.busListener = RegisterCommBusListener();
                    connect(this.busListener, getManager, state => message.set(labels[state]));
                } catch (error) { message.set(labels.busError); }
            };
            start();
        } catch (error) { message.set(labels.busError); }
    }
    render() { return FSComponent.buildComponent(AeroView, {bus:this.bus}); }
}

Efb.use(AeroEFB);
