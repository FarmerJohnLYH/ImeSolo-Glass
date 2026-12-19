// Run in an isolated interactive desktop. Uses a separate foreground process
// and a non-Edit window class, not a copy of the delivery state machine.
#include <windows.h>
#include <cstdio>
#include <string>
HWND frame,child,app;
bool lost=false,visible=false;
int changes=0;
POINT mouse;
LRESULT CALLBACK win(HWND w,UINT m,WPARAM a,LPARAM b){
    if(m==WM_COMMAND&&HIWORD(a)==EN_CHANGE)++changes;
    if(m==WM_ENTERMENULOOP){lost=true;EndMenu();}
    return DefWindowProcW(w,m,a,b);
}
void tick(bool test=true){
    MSG msg{};
    while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)){TranslateMessage(&msg);DispatchMessageW(&msg);}
    if(test){
        POINT p{};GetCursorPos(&p);
        lost|=GetForegroundWindow()!=frame||GetFocus()!=child||p.x!=mouse.x||p.y!=mouse.y;
        visible|=IsWindowVisible(app)!=FALSE;
    }
    Sleep(10);
}
void chord(){
    keybd_event(VK_LMENU,0,0,0);keybd_event(VK_F2,0,0,0);
    for(int i=0;i<12;++i)tick();
    keybd_event(VK_F2,0,KEYEVENTF_KEYUP,0);keybd_event(VK_LMENU,0,KEYEVENTF_KEYUP,0);
}
int wmain(){
    setvbuf(stdout,nullptr,_IONBF,0);
    auto end=CreateEventW(nullptr,TRUE,FALSE,L"Local\\ImeSoloFixtureEnd");
    for(int i=0;i<1500&&!app;++i){app=FindWindowW(L"ImeSolo.LocalEvaluation.Tray",nullptr);Sleep(10);}
    if(!app){puts("FAIL tray missing");return 1;}
    WNDCLASSW wc{};wc.hInstance=GetModuleHandleW(nullptr);wc.lpfnWndProc=win;wc.lpszClassName=L"Chrome_WidgetWin_1";
    RegisterClassW(&wc);
    HMENU menu=CreateMenu();AppendMenuW(menu,MF_STRING,1,L"&File");
    frame=CreateWindowW(wc.lpszClassName,L"Focus test",WS_OVERLAPPEDWINDOW|WS_VISIBLE,30,30,800,400,nullptr,menu,wc.hInstance,nullptr);
    WNDCLASSW ec{};GetClassInfoW(nullptr,L"EDIT",&ec);ec.hInstance=wc.hInstance;ec.lpszClassName=L"Chrome_RenderWidgetHostHWND";RegisterClassW(&ec);
    child=CreateWindowW(ec.lpszClassName,L"AB",WS_VISIBLE|WS_CHILD|ES_MULTILINE,0,0,600,240,frame,nullptr,wc.hInstance,nullptr);
    SetForegroundWindow(frame);SetFocus(child);SendMessageW(child,EM_SETSEL,1,1);
    for(int i=0;i<25;++i)tick(false);
    if(!child||GetFocus()!=child||GetForegroundWindow()!=frame){puts("FAIL initial focus");return 2;}
    GetCursorPos(&mouse);changes=0;
    puts("START ALT F2");
    chord();
    auto until=GetTickCount64()+90000;
    while(WaitForSingleObject(end,0)!=WAIT_OBJECT_0&&GetTickCount64()<until)tick();
    if(WaitForSingleObject(end,0)!=WAIT_OBJECT_0){puts("FAIL audio timeout");return 3;}
    printf("audio done changes=%d lost=%d\n",changes,lost);
    for(int i=0;i<150&&changes<13;++i)tick();
    bool streamed=changes>0;
    chord();
    for(int i=0;i<3000&&GetWindowTextLengthW(child)<28;++i)tick();
    for(int i=0;i<40;++i)tick();
    wchar_t value[256]{};GetWindowTextW(child,value,256);
    wchar_t expected[]=L"A立法机关采纳了第二种意见。立法机关采纳了第二种意见。B";
    auto sel=SendMessageW(child,EM_GETSEL,0,0);
    bool correct=std::wstring(value)==expected&&LOWORD(sel)==wcslen(expected)-1&&LOWORD(sel)==HIWORD(sel);
    printf("changes=%d len=%u caret=%u lost=%d visible=%d exact=%d\n",changes,unsigned(wcslen(value)),LOWORD(sel),lost,visible,correct);
    PostMessageW(app,WM_CLOSE,0,0);
    return !streamed||lost||!visible||!correct?4:0;
}
