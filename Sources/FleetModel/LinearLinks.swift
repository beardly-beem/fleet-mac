/// Where Linear issue ids in card and chat text link to. Set both to your own Linear workspace
/// slug (the part after linear.app/) and the team keys whose issue ids should become links.
/// Keep them in step with `linear.workspace` and `linear.team_keys` in the fleet's config.json.
public enum LinearLinks {
    public static let workspace = "your-workspace"
    public static let teamKeys = ["ABC", "ENG", "OPS"]
}
