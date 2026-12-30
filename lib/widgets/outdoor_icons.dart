import 'package:flutter/material.dart';

/// 全应用统一图标规范（线型）：
/// - 风格：一律使用 Material Icons Outlined 线型图标，不混用面型 / 填充图标；
///   选中态、强调态用颜色与底色表达，不通过切换面型表达。
/// - 取用：页面禁止直接写 Icons.xxx / CupertinoIcons.xxx，统一从 [AppIcons] 取。
/// - 尺寸：行内数据 12–14，控件 / 筛选 18，导航栏 / 悬浮按钮 22，空态与占位 28–30。
class AppIcons {
  const AppIcons._();

  // 山野与户外语义
  static const IconData mountain = Icons.terrain_outlined;
  static const IconData contour = Icons.terrain_outlined;
  static const IconData elevation = Icons.terrain_outlined;
  static const IconData profile = Icons.show_chart_outlined;
  static const IconData kilometer = Icons.square_foot_outlined;
  static const IconData route = Icons.route_outlined;
  static const IconData explore = Icons.explore_outlined;
  static const IconData hiking = Icons.directions_walk_outlined;
  static const IconData forest = Icons.park_outlined;
  static const IconData camp = Icons.cabin_outlined;
  static const IconData campfire = Icons.local_fire_department_outlined;
  static const IconData ascent = Icons.trending_up_outlined;
  static const IconData landscape = Icons.landscape_outlined;

  // 首页入口与导航
  static const IconData importTrack = Icons.upload_file_outlined;
  // 收藏态仍用线型心形，靠颜色区分
  static const IconData favorite = Icons.favorite_border_rounded;
  static const IconData favoriteBorder = Icons.favorite_border_rounded;
  static const IconData favoriteBroken = Icons.heart_broken_outlined;
  static const IconData search = Icons.search_outlined;
  static const IconData close = Icons.close_outlined;
  static const IconData settings = Icons.settings_outlined;
  static const IconData back = Icons.arrow_back_outlined;
  static const IconData forward = Icons.arrow_forward_outlined;
  static const IconData chevronRight = Icons.chevron_right_outlined;
  static const IconData expandMore = Icons.expand_more_outlined;
  static const IconData sort = Icons.swap_vert_outlined;
  static const IconData more = Icons.more_horiz_outlined;
  static const IconData up = Icons.keyboard_arrow_up_outlined;
  static const IconData heading = Icons.navigation_outlined;

  // 轨迹操作
  static const IconData refresh = Icons.refresh_outlined;
  static const IconData download = Icons.download_outlined;
  static const IconData downloads = Icons.download_outlined;
  static const IconData exportGpx = Icons.file_download_outlined;
  static const IconData share = Icons.share_outlined;
  static const IconData offline = Icons.cloud_download_outlined;
  static const IconData offlineDone = Icons.cloud_done_outlined;
  static const IconData delete = Icons.delete_outlined;
  static const IconData fullscreen = Icons.fullscreen_outlined;
  static const IconData layers = Icons.layers_outlined;
  static const IconData satellite = Icons.satellite_alt_outlined;
  static const IconData hillshade = Icons.landscape_outlined;
  static const IconData terrain3d = Icons.view_in_ar_outlined;
  static const IconData ruler = Icons.straighten_outlined;
  static const IconData copy = Icons.content_copy_outlined;
  static const IconData navigation = Icons.navigation_outlined;
  static const IconData reverse = Icons.swap_horiz_outlined;
  static const IconData location = Icons.location_on_outlined;
  static const IconData myLocation = Icons.my_location_outlined;
  // 适应轨迹：轨迹路径图标，和“全屏”的方框箭头区分开
  static const IconData fitTrack = Icons.route_outlined;
  static const IconData undo = Icons.undo_outlined;

  // 导航与播放
  static const IconData turnLeft = Icons.turn_left_outlined;
  static const IconData turnRight = Icons.turn_right_outlined;
  static const IconData uTurnLeft = Icons.u_turn_left_outlined;
  static const IconData play = Icons.play_arrow_outlined;
  static const IconData pause = Icons.pause_outlined;
  static const IconData voice = Icons.volume_up_outlined;

  // 原生数据补充（下降 / 最低海拔 / 平均速度 / 点数 / 标注点 / 互动）
  static const IconData descent = Icons.trending_down_outlined;
  static const IconData minElevation = Icons.vertical_align_bottom_outlined;
  static const IconData speed = Icons.speed_outlined;
  static const IconData trackPoints = Icons.scatter_plot_outlined;
  static const IconData marker = Icons.flag_outlined;

  // 标注点分类（同一线型家族）
  static const IconData waterSource = Icons.water_drop_outlined;
  static const IconData campSite = Icons.cabin_outlined;
  static const IconData peakSite = Icons.terrain_outlined;
  static const IconData junction = Icons.call_split_outlined;
  static const IconData parking = Icons.local_parking_outlined;
  static const IconData toilet = Icons.wc_outlined;
  static const IconData supply = Icons.storefront_outlined;
  static const IconData viewpoint = Icons.visibility_outlined;
  static const IconData shelter = Icons.cottage_outlined;
  static const IconData village = Icons.holiday_village_outlined;
  static const IconData transit = Icons.directions_bus_outlined;
  static const IconData comment = Icons.chat_bubble_outline_rounded;
  static const IconData collect = Icons.bookmark_outline_rounded;
  static const IconData like = Icons.thumb_up_outlined;
  static const IconData difficulty = Icons.local_fire_department_outlined;

  // 内容与占位
  static const IconData photo = Icons.photo_library_outlined;
  static const IconData photoLibrary = Icons.photo_library_outlined;
  static const IconData thumb = Icons.image_outlined;
  static const IconData grid = Icons.grid_view_outlined;
  static const IconData date = Icons.calendar_month_outlined;
  static const IconData clock = Icons.access_time_outlined;

  // 账号与状态
  static const IconData person = Icons.person_outlined;
  static const IconData account = Icons.account_circle_outlined;
  static const IconData phone = Icons.smartphone_outlined;
  static const IconData lock = Icons.lock_outline_rounded;
  static const IconData shield = Icons.verified_user_outlined;
  static const IconData eye = Icons.visibility_outlined;
  static const IconData eyeOff = Icons.visibility_off_outlined;
  static const IconData error = Icons.error_outline_rounded;
  static const IconData warning = Icons.warning_amber_rounded;
  static const IconData check = Icons.check_circle_outlined;
  static const IconData checkMark = Icons.check_outlined;
  static const IconData wifiOff = Icons.wifi_off_outlined;

  // 天气（同一线型家族）
  static const IconData sunny = Icons.wb_sunny_outlined;
  static const IconData partlyCloudy = Icons.wb_cloudy_outlined;
  static const IconData cloudy = Icons.cloud_outlined;
  static const IconData drizzle = Icons.grain_outlined;
  static const IconData rain = Icons.water_drop_outlined;
  static const IconData snow = Icons.ac_unit_outlined;
  static const IconData wind = Icons.air_outlined;
  static const IconData thunder = Icons.thunderstorm_outlined;
}
