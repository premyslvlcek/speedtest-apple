//
//  ProLimits.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

/// What the free version allows. The features that enforce a limit check it in their reducers and open the paywall
/// with the matching `Paywall.Reason`.
public enum ProLimits {
    /// Saved servers a free user can add. More stay usable (bought and then refunded, say); only adding is stopped.
    public static let freeSavedServers = 1
    /// The newest runs the free History shows. Older ones stay in the database and come back with Pro.
    public static let freeHistoryRuns = 20
}
