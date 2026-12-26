A software virtual GPU that adds OpenGL, Vulkan capabilities, and combined with Windows 11's built in translation layer that runs DX12 code on the CPU, this allows for some more games to run in a system with no 3D GPU drivers, although the performance is kinda crappy...

As of December, 2026, two applications are confirmed to (partially) work on the virtual GPU: 3D Mark and Human Fall Flat. In 3D Mark Time Spy's Graphics Test 1 (Windowed mode, 1440p), the software GPU can display the first frame very very slowly, and then it either got stuck or took too long to render the next frame that I gave up and closed it. In Human Fall Flat, the software allows you to get into the main menu, but starting any game will crash it/halt it. The software is tested on a VMWare virtual machine running Windows 11 24H2 LTSC, with 12 CPU cores and 32GB of RAM.

Basic Usage: To install the driver, run install.bat. To uninstall, run uninstall.bat. To run the two applications verified to (partially) work, run 3DMark.bat/HumanFallFlat.bat (assuming you have steam and those two apps installed) Launching the game via Steam will most likely fail.

*Update 2026/12/23* The "Water" level in Human Fall Flat can now be loaded and playable.

*Update 2026/12/26* 3D Mark Time Spy can now complete a full test run.

一个支持OpenGL, Vulkan的虚拟显示适配器。和Windows 11自带的用CPU运行Direct X 12的功能相结合，这个软件可以运行在没有3D显卡驱动的情况下运行更多的应用程序，虽然性能堪忧。。。

在2026年12月22日，有两个应用被确认可以（部分）兼容这个虚拟显示适配器： 3D Mark和《人类一败涂地Human Fall Flat》。3D Mark的Time Spy的显卡测试1（在窗口模式，1440p下）可以极其缓慢地渲染出第一帧，之后要么是卡死了，要么是渲染太慢了，然后我在耐心耗尽后把它关闭了。《人类一败涂地Human Fall Flat》可以在低分辨率下进入主界面，但是选择地图后会闪退。测试系统为一个Windows 11 24H2 LTSC的VMWare虚拟机，配有12个处理器核心以及32GB内存。

使用方式：用install.bat安装驱动，用uninstall.bat卸载驱动。如果要运行之前提到的两个被验证可以部分运行的程序运行3DMark.bat/HumanFallFlat.bat（前提是电脑上安装了steam并且安装了这两个应用）。通过Steam打开游戏大概率会失败。

*2026/12/23更新* 《人类一败涂地》里面的“水”关卡可以正常加载并且可玩了

*2026/12/26更新* 3D Mark Time Spy可以正常运行了。

<img width="1541" height="921" alt="3dmark" src="https://github.com/user-attachments/assets/9bfb012a-c198-441f-a469-57b7735ba2a5" />

<img width="1495" height="923" alt="humanfallflat" src="https://github.com/user-attachments/assets/82aa402f-95cf-4bdb-b066-cda651b055d1" />

<img width="1478" height="924" alt="Screenshot from 2026-12-23 23-25-19" src="https://github.com/user-attachments/assets/82358458-da82-453c-af5b-9bb4852d075c" />
