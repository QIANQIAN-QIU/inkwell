import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../data/materials.dart';
import 'common.dart';

/// 写作素材：诗词、成语、好词好句、人物/景物描写。
class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});

  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  final _query = TextEditingController();
  String _category = '全部';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = searchMaterials(_query.text, category: _category);
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('写作素材')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: TextField(
              controller: _query,
              decoration: InputDecoration(
                hintText: '搜「雪」「离别」「成语」……',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: AppColors.line, width: 0.7),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: AppColors.line, width: 0.7),
                ),
              ),
              style: const TextStyle(fontSize: 13),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              children: ['全部', ...materialCategories]
                  .map((c) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(c, style: const TextStyle(fontSize: 11.5)),
                          selected: _category == c,
                          showCheckmark: false,
                          selectedColor: AppColors.accent,
                          labelStyle: TextStyle(
                              color: _category == c ? Colors.white : AppColors.inkSoft),
                          onSelected: (_) => setState(() => _category = c),
                        ),
                      ))
                  .toList(),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const EmptyState(
                    icon: Icons.menu_book_outlined,
                    title: '没找到',
                    description: '换个词试试，或者切到「全部」。',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (_, i) {
                      final e = list[i];
                      return InkWell(
                        borderRadius: BorderRadius.circular(9),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: e.content));
                          toast(context, '已复制');
                        },
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppColors.line, width: 0.7),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: AppColors.accentSoft,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(e.category,
                                        style: const TextStyle(
                                            fontSize: 9.5, color: AppColors.accent, height: 1.5)),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(e.title,
                                        style: const TextStyle(
                                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  ),
                                  const Icon(Icons.copy_all_outlined,
                                      size: 15, color: AppColors.inkSoft),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(e.content,
                                  style: const TextStyle(fontSize: 12.5, height: 1.7)),
                              if (e.note.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(e.note,
                                    style: const TextStyle(
                                        fontSize: 10.5, color: AppColors.inkSoft)),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
