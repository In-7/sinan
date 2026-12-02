import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sinan/src/editor/keys/block_outdent_command.dart';

/// Shift+Tab 提升非白名单块（2026-12-02 用户实报「按着没反应」）。
///
/// 官方 `outdentCommand` 的 `isOutdentable` 要求被提升的块 ∈ `indentableBlockTypes`
///（Paragraph / 三种列表），图片 / 代码 / 表格 / callout 等全部被拒、handler 吞键
/// 不做事。第一派定案后层级只靠 Tab / Shift+Tab，这条缺口必须补。
///
/// 闸门钉两件事：
/// ① 落点路径 = 父块的 `path.next`（兄弟位置，同层、不动子树）；
/// ② 命令键名与白名单分工不被后续改动打破。
void main() {
  /// 用 JSON 构造整棵树（`Node.fromJson` 才会正确挂 parent / 算 path）。
  /// 结构：page → [0] 段落「我在这里」→ [0,0] 图片。
  Document docWithImageChild({int imageCount = 1}) => Document.fromJson(
    <String, dynamic>{
      'document': <String, dynamic>{
        'id': 'root001',
        'type': 'page',
        'children': <dynamic>[
          <String, dynamic>{
            'id': 'parent01',
            'type': 'paragraph',
            'data': <String, dynamic>{
              'delta': <dynamic>[
                <String, dynamic>{'insert': '我在这里'},
              ],
            },
            'children': <dynamic>[
              for (int i = 0; i < imageCount; i++)
                <String, dynamic>{
                  'id': 'image${i.toString().padLeft(3, '0')}',
                  'type': 'image',
                  'data': <String, dynamic>{
                    'url': 'https://example.com/$i.png',
                  },
                },
            ],
          },
        ],
      },
    },
  );

  group('提升落点：父块之后（兄弟）', () {
    test('图片子块 → 父块的 next，与父同层', () {
      final Document doc = docWithImageChild();
      final Node parent = doc.nodeAtPath(<int>[0])!;
      final Node image = doc.nodeAtPath(<int>[0, 0])!;
      expect(parent.path, equals(<int>[0]));
      expect(image.path, equals(<int>[0, 0]));

      final Path? target = sinanOutdentTargetPath(<Node>[image]);
      expect(target, equals(<int>[1]), reason: '提升到父 [0] 之后 = [1]，不是 [0,0,0]');
    });

    test('多块一起提升 → 仍落在父的 next（保持顺序）', () {
      final Document doc = docWithImageChild(imageCount: 2);
      final List<Node> images = <Node>[
        doc.nodeAtPath(<int>[0, 0])!,
        doc.nodeAtPath(<int>[0, 1])!,
      ];
      expect(
        sinanOutdentTargetPath(images),
        equals(<int>[1]),
        reason: '两块整体搬到父之后，顺序由 insertNodes 保持',
      );
    });

    test('顶层块 / 跨层选区 → 不提升（返回 null）', () {
      final Document doc = docWithImageChild();
      expect(
        sinanOutdentTargetPath(<Node>[doc.nodeAtPath(<int>[0])!]),
        isNull,
        reason: '顶层无父块',
      );
      expect(sinanOutdentTargetPath(<Node>[]), isNull, reason: '空选区');

      // 段落 + 它的图片子块同时选中 = 跨层，拒绝（避免拆散子树）。
      expect(
        sinanOutdentTargetPath(<Node>[
          doc.nodeAtPath(<int>[0])!,
          doc.nodeAtPath(<int>[0, 0])!,
        ]),
        isNull,
        reason: '跨层（父子同时选中）不提升，避免拆散子树',
      );
    });

    test('深层嵌套子块 → 父的 next（只升一层）', () {
      final Document doc = Document.fromJson(<String, dynamic>{
        'document': <String, dynamic>{
          'id': 'root001',
          'type': 'page',
          'children': <dynamic>[
            <String, dynamic>{
              'id': 'nodeaaa',
              'type': 'paragraph',
              'data': <String, dynamic>{
                'delta': <dynamic>[
                  <String, dynamic>{'insert': 'a'},
                ],
              },
              'children': <dynamic>[
                <String, dynamic>{
                  'id': 'nodebbb',
                  'type': 'paragraph',
                  'data': <String, dynamic>{
                    'delta': <dynamic>[
                      <String, dynamic>{'insert': 'b'},
                    ],
                  },
                  'children': <dynamic>[
                    <String, dynamic>{
                      'id': 'nodeccc',
                      'type': 'image',
                      'data': <String, dynamic>{
                        'url': 'https://example.com/c.png',
                      },
                    },
                  ],
                },
              ],
            },
          ],
        },
      });
      final Node deep = doc.nodeAtPath(<int>[0, 0, 0])!;
      expect(deep.path, equals(<int>[0, 0, 0]));
      expect(
        sinanOutdentTargetPath(<Node>[deep]),
        equals(<int>[0, 1]),
        reason: '只升一层：从 b 的孩子变成 a 的孩子',
      );
    });
  });

  test('命令绑定 shift+tab', () {
    expect(sinanOutdentCommand.command, 'shift+tab');
    expect(sinanOutdentCommand.keybindings, isNotEmpty);
  });

  test('白名单分工：图片不在官方白名单（本命令的补位前提）', () {
    expect(
      indentableBlockTypes.contains(ImageBlockKeys.type),
      isFalse,
      reason: '若官方哪天把图片纳入白名单，本命令的 handler 会把图片交回官方，'
          '届时这套补位自然失效——这条断言提醒重新评估',
    );
  });
}
