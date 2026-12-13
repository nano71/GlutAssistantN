import 'package:flutter/services.dart';
import 'package:glutassistantn/config.dart';
import 'package:glutassistantn/widget/cards.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';

import '/widget/bars.dart';

class AboutPage extends StatefulWidget {
  final String title;

  AboutPage({Key? key, this.title = "说明"}) : super(key: key);

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          TopNavigationBar(
            "说明",
            InkWell(
              child: Icon(
                Remix.close_line,
                size: 24,
                color: readTextColor(),
              ),
              onTap: () {
                Navigator.of(context).pop();
              },
            ),
            readBackgroundColor(),
            readTextColor(),
          ),
          SliverToBoxAdapter(
            child: Container(
              margin: EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: Text(
                "一些有必要的说明",
                style: TextStyle(color: Colors.grey),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(16, 32, 16, 64),
              child: OptionsCard(
                child: Theme(
                  data: Theme.of(context).copyWith(
                    splashColor: Colors.transparent,
                    highlightColor: Colors.transparent,
                    hoverColor: Colors.transparent,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExpansionTile(
                          shape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          collapsedShape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          initiallyExpanded: true,
                          collapsedIconColor: readColor(),
                          iconColor: readColor(),
                          textColor: readTextColor(),
                          collapsedTextColor: readTextColor(),
                          tilePadding: EdgeInsets.fromLTRB(0, 0, 0, 0),
                          title: _infoItem(Icons.privacy_tip_outlined, EdgeInsets.fromLTRB(16, 14, 0, 14), "隐私"),
                          children: [
                            Container(
                              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Text(
                                "本 APP 的网络通信仅访问教务服务器、校园网认证中心（rz.glutnn.cn）及连通性探测端点（connect.rom.miui.com，仅用于判断本机是否已联网，不发送任何个人信息）、日活数据收集与版本更新检查；校园网账号密码仅保存在本机加密存储（Android Keystore）中，不会上传到任何第三方。",
                                style: TextStyle(color: Colors.grey),
                              ),
                            ),
                          ]),
                      ExpansionTile(
                          shape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          collapsedShape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          initiallyExpanded: true,
                          collapsedIconColor: readColor(),
                          iconColor: readColor(),
                          textColor: readTextColor(),
                          collapsedTextColor: readTextColor(),
                          tilePadding: EdgeInsets.fromLTRB(0, 0, 0, 0),
                          title: _infoItem(Icons.insert_emoticon_sharp, EdgeInsets.fromLTRB(16, 14, 0, 14), "可信"),
                          children: [
                            Container(
                              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Text(
                                "我是一名本校学生，也是学校计算机应用系官网唯一前端开发者，编写此 APP 是出于对学校的热爱，如果你并不信任此 APP，卸载即可",
                                style: TextStyle(color: Colors.grey),
                              ),
                            ),
                          ]),
                      ExpansionTile(
                          shape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          collapsedShape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          initiallyExpanded: true,
                          collapsedIconColor: readColor(),
                          iconColor: readColor(),
                          textColor: readTextColor(),
                          collapsedTextColor: readTextColor(),
                          tilePadding: EdgeInsets.fromLTRB(0, 0, 0, 0),
                          title: _infoItem(Icons.check_circle_outline, EdgeInsets.fromLTRB(16, 14, 0, 14), "验证"),
                          children: [
                            Container(
                              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Text(
                                "初次使用时需要进行一次登录，以后执行的任何操作只需要输入验证码即可，每验证一次可以获得15分钟的免验证操作",
                                style: TextStyle(color: Colors.grey),
                              ),
                            ),
                          ]),
                      ExpansionTile(
                          shape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          collapsedShape: RoundedRectangleBorder(
                            side: BorderSide.none,
                          ),
                          initiallyExpanded: true,
                          collapsedIconColor: readColor(),
                          iconColor: readColor(),
                          textColor: readTextColor(),
                          collapsedTextColor: readTextColor(),
                          tilePadding: EdgeInsets.fromLTRB(0, 0, 0, 0),
                          title: _infoItem(Icons.feedback_outlined, EdgeInsets.fromLTRB(16, 14, 0, 14), "反馈"),
                          children: [
                            Container(
                              padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
                              child: Text(
                                "鼓励大家在 Github 上给这个项目提 issue，你也可以点击下面的 QQ 号或 WX 号来联系我😋",
                                style: TextStyle(color: Colors.grey),
                              ),
                            ),
                            Container(
                              padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        "QQ:",
                                        style: TextStyle(color: Colors.grey),
                                      ),
                                      Builder(
                                        builder: (BuildContext context) {
                                          return TextButton(
                                            onPressed: () {
                                              Clipboard.setData(ClipboardData(text: "1742968988"));
                                              ScaffoldMessenger.of(context).removeCurrentSnackBar();
                                              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "复制成功!"));
                                            },
                                            child: Text(
                                              "1742968988",
                                              style: TextStyle(color: Colors.blue),
                                            ),
                                          );
                                        },
                                      )
                                    ],
                                  ),
                                  Row(
                                    children: [
                                      Text(
                                        "WX:",
                                        style: TextStyle(color: Colors.grey),
                                      ),
                                      Builder(builder: (BuildContext context) {
                                        return TextButton(
                                          onPressed: () {
                                            Clipboard.setData(ClipboardData(text: "13520944872"));
                                            ScaffoldMessenger.of(context).removeCurrentSnackBar();
                                            ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "复制成功!"));
                                          },
                                          child: Text(
                                            "13520944872",
                                            style: TextStyle(color: Colors.green),
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ])
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _infoItem(IconData icon, EdgeInsets padding, String title) {
  return Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Row(
        children: [
          Icon(icon),
          Container(
            padding: padding,
            child: Text(
              title,
              style: TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
    ],
  );
}
