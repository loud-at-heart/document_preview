#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint document_preview.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'document_preview'
  s.version          = '0.2.0'
  s.summary          = 'Offline document preview for Flutter: PDF via the OS renderer (PdfRenderer/PDFKit), DOCX and RTF via bundled JS in a WebView, with first-page thumbnails.'
  s.description      = <<-DESC
Offline document preview for Flutter: PDF via the OS renderer (PdfRenderer/PDFKit), DOCX and RTF via bundled JS in a WebView, with first-page thumbnails.
                       DESC
  s.homepage         = 'https://github.com/loud-at-heart/document_preview'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'loud-at-heart' => 'https://github.com/loud-at-heart' }
  s.source           = { :path => '.' }
  s.source_files = 'document_preview/Sources/document_preview/**/*'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '10.15'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
  s.frameworks = 'PDFKit', 'QuickLookThumbnailing'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'document_preview_privacy' => ['document_preview/Sources/document_preview/PrivacyInfo.xcprivacy']}
end
