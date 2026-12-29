# v38 iOS 桌面小工具：把 ios_extra/WordWidget 加成 Runner 內嵌的 WidgetKit 擴充（patch_ios.sh 呼叫）。
# 比照奇門 qimen-compass scripts/ios_add_widget.rb。ios/ 由 CI flutter create 產生，每次建置重新加 target。
require 'xcodeproj'

proj_path = 'ios/Runner.xcodeproj'
project = Xcodeproj::Project.open(proj_path)
runner = project.targets.find { |t| t.name == 'Runner' }
abort('找不到 Runner target') unless runner
exit 0 if project.targets.any? { |t| t.name == 'WordWidget' }

# Runner：App Group 頻道、共用的 WordGroup／WordIntents（發音 AudioPlaybackIntent 在 App 程序執行）
runner_group = project.main_group.find_subpath('Runner', false)
%w[AppGroupChannel.swift WordGroup.swift WordIntents.swift].each do |f|
  runner.add_file_references([runner_group.new_reference(f)])
end
runner.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
  flags = Array(c.build_settings['OTHER_LDFLAGS'] || ['$(inherited)'])
  c.build_settings['OTHER_LDFLAGS'] = flags + ['-weak_framework', 'AppIntents']
end

widget = project.new_target(:app_extension, 'WordWidget', :ios, '17.0', nil, :swift)
group = project.main_group.new_group('WordWidget', 'WordWidget')
%w[WordWidget.swift WordGroup.swift WordIntents.swift].each do |f|
  widget.add_file_references([group.new_reference(f)])
end
group.new_reference('Info.plist')
group.new_reference('WordWidget.entitlements')
widget.add_system_framework(%w[WidgetKit SwiftUI AppIntents])
widget.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'tw.bcc.englishapp.WordWidget'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['INFOPLIST_FILE'] = 'WordWidget/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['CODE_SIGN_ENTITLEMENTS'] = 'WordWidget/WordWidget.entitlements'
  s['SWIFT_VERSION'] = '5.0'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['SKIP_INSTALL'] = 'YES'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
end

# 內嵌到 Runner；放在 Thin Binary 腳本之前，避免 Xcode 15+「Cycle inside Runner」
runner.add_dependency(widget)
embed = project.new(Xcodeproj::Project::Object::PBXCopyFilesBuildPhase)
embed.name = 'Embed Foundation Extensions'
embed.symbol_dst_subfolder_spec = :plug_ins
bf = embed.add_file_reference(widget.product_reference)
bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
thin = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
if thin
  runner.build_phases.insert(thin, embed)
else
  runner.build_phases << embed
end

project.save
puts '已加入 WordWidget 擴充（tw.bcc.englishapp.WordWidget）'
